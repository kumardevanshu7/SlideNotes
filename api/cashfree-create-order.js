const {
  CF_API_VERSION,
  getDb,
  getAppBaseUrl,
  getCashfreeConfig,
  isValidTierId,
  resolvePlanMeta,
  getEffectivePricingConfig,
  recordOrderAttempt,
  verifyOptionalUserToken,
} = require('./_firebase_admin');

// Best-effort in-memory per-IP rate limit (complements Firestore per-email check)
const ipRateBuckets = new Map();
const IP_WINDOW_MS = 5 * 60 * 1000;
const IP_MAX_REQUESTS = 15;

function isIpRateLimited(req) {
  const fwd = String((req.headers && req.headers['x-forwarded-for']) || '');
  const ip =
    fwd.split(',')[0].trim() ||
    (req.socket && req.socket.remoteAddress) ||
    'unknown';
  const now = Date.now();
  const prev = (ipRateBuckets.get(ip) || []).filter((t) => now - t < IP_WINDOW_MS);
  if (prev.length >= IP_MAX_REQUESTS) {
    ipRateBuckets.set(ip, prev);
    return true;
  }
  prev.push(now);
  ipRateBuckets.set(ip, prev);
  return false;
}

async function isEmailBurstLimited(email) {
  try {
    const db = getDb();
    const snap = await db
      .collection('payment_transactions')
      .where('email', '==', email)
      .limit(25)
      .get();
    const cutoff = Date.now() - 10 * 60 * 1000;
    let recentPending = 0;
    for (const doc of snap.docs) {
      const d = doc.data() || {};
      if (String(d.status || '').toUpperCase() === 'PENDING') {
        const ts = Date.parse(d.createdAt || d.updatedAt || '');
        if (!Number.isNaN(ts) && ts >= cutoff) {
          recentPending++;
        }
      }
    }
    return recentPending >= 5;
  } catch (err) {
    console.warn('Email burst check skipped:', err?.message);
    return false;
  }
}

module.exports = async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({
      ok: true,
      service: 'Slide Notes Cashfree Order Creator',
    });
  }

  if (req.method !== 'POST') {
    res.setHeader('Allow', 'GET, POST');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  const { appId, secretKey, baseUrl } = getCashfreeConfig();
  if (!appId || !secretKey) {
    return res.status(500).json({
      ok: false,
      error: 'Cashfree server credentials are not configured',
    });
  }

  if (isIpRateLimited(req)) {
    return res.status(429).json({
      ok: false,
      error: 'Too many order attempts. Please wait a few minutes and try again.',
    });
  }

  let verifiedUser = null;
  try {
    verifiedUser = await verifyOptionalUserToken(req);
  } catch (authErr) {
    return res
      .status(authErr.statusCode || 401)
      .json({ ok: false, error: authErr.message || 'Unauthorized' });
  }

  if (process.env.REQUIRE_CREATE_ORDER_AUTH === 'true' && !verifiedUser) {
    return res.status(401).json({
      ok: false,
      error: 'Sign in required before creating an order',
    });
  }

  let body = req.body || {};
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch (_) {
      return res.status(400).json({ ok: false, error: 'Invalid JSON body' });
    }
  }

  const email = verifiedUser
    ? String(verifiedUser.email).trim().toLowerCase()
    : String(body.email || '').trim().toLowerCase();
  const name =
    String(
      (verifiedUser && verifiedUser.name) || body.name || 'Slide Notes User'
    )
      .trim()
      .slice(0, 80) || 'Slide Notes User';
  const uid =
    String((verifiedUser && verifiedUser.uid) || body.uid || '')
      .trim()
      .replace(/[^a-zA-Z0-9_-]/g, '')
      .slice(0, 48) || 'user';
  const phone =
    String(body.phone || '9999999999')
      .replace(/[^0-9]/g, '')
      .slice(-10) || '9999999999';
  const tierId = String(body.tierId || 'monthly_30d').trim();

  if (!email || !email.includes('@') || email.length > 254) {
    return res
      .status(400)
      .json({ ok: false, error: 'Valid Google email is required' });
  }

  if (!isValidTierId(tierId)) {
    return res.status(400).json({ ok: false, error: 'Invalid plan tierId' });
  }

  if (await isEmailBurstLimited(email)) {
    return res.status(429).json({
      ok: false,
      error: 'Too many pending orders for this account. Please wait a few minutes.',
    });
  }

  const db = getDb();
  const pricing = await getEffectivePricingConfig(db);
  const meta = resolvePlanMeta({ tierId, plans: pricing.plans });
  const linkId = `snl_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
  const orderId = `sn_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
  const host = getAppBaseUrl();
  const safePhone = phone.length === 10 ? phone : '9999999999';

  let linkFallbackReason = null;
  try {
    // 1. Prefer Cashfree Payment Links API (hosted on payments.cashfree.com -> no domain whitelisting block)
    try {
      const expiresAt = new Date(
        Date.now() + 24 * 60 * 60 * 1000
      ).toISOString();
      const linkRes = await fetch(`${baseUrl}/links`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-api-version': CF_API_VERSION,
          'x-client-id': appId,
          'x-client-secret': secretKey,
        },
        body: JSON.stringify({
          link_id: linkId,
          link_amount: meta.amountInr,
          link_currency: 'INR',
          link_purpose: `Slide Notes ${meta.title}`,
          link_expiry_time: expiresAt,
          customer_details: {
            customer_name: name,
            customer_email: email,
            customer_phone: safePhone,
          },
          link_notify: {
            send_sms: false,
            send_email: false,
          },
          link_meta: {
            return_url: `${host}/api/cashfree-checkout?returned=1&order_id=${encodeURIComponent(linkId)}`,
            notify_url: `${host}/api/cashfree-webhook`,
            upi_intent: true,
          },
          link_notes: {
            plan: meta.plan,
            email,
          },
        }),
      });
      const linkJson = await linkRes.json();
      if (linkRes.ok && linkJson.link_url) {
        const finalLinkId = linkJson.link_id || linkId;
        const checkoutUrl = `${host}/api/cashfree-checkout?linkUrl=${encodeURIComponent(linkJson.link_url)}&orderId=${encodeURIComponent(finalLinkId)}`;
        try {
          await recordOrderAttempt({
            orderId: finalLinkId,
            email,
            customerName: name,
            customerPhone: safePhone,
            plan: meta.plan,
            productTitle: `Slide Notes ${meta.title}`,
            amountInr: meta.amountInr,
            durationDays: meta.durationDays,
            source: 'cashfree',
            status: 'PENDING',
            checkoutUrl,
          });
        } catch (logErr) {
          console.warn('Could not log pending payment link:', logErr?.message);
        }
        return res.status(200).json({
          ok: true,
          orderId: finalLinkId,
          paymentSessionId: String(linkJson.cf_link_id || ''),
          checkoutUrl,
          amountInr: meta.amountInr,
          plan: meta.plan,
          links: {},
        });
      }
      linkFallbackReason = linkJson.message || `HTTP ${linkRes.status}`;
    } catch (linkErr) {
      linkFallbackReason =
        (linkErr && linkErr.message) || 'Payment Link request failed';
      console.warn('Payment Link fallback to PG order:', linkFallbackReason);
    }

    // 2. Fallback: Create PG Order on Cashfree
    const orderRes = await fetch(`${baseUrl}/orders`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-api-version': CF_API_VERSION,
        'x-client-id': appId,
        'x-client-secret': secretKey,
      },
      body: JSON.stringify({
        order_id: orderId,
        order_amount: meta.amountInr,
        order_currency: 'INR',
        customer_details: {
          customer_id: uid,
          customer_name: name,
          customer_email: email,
          customer_phone: safePhone,
        },
        order_meta: {
          return_url: `${host}/api/cashfree-checkout?returned=1&order_id={order_id}`,
          notify_url: `${host}/api/cashfree-webhook`,
        },
        order_tags: {
          plan: meta.plan,
          email,
        },
        order_note: `Slide Notes ${meta.title}`,
      }),
    });

    const orderJson = await orderRes.json();
    if (!orderRes.ok || !orderJson.payment_session_id) {
      return res.status(orderRes.status || 502).json({
        ok: false,
        error: orderJson.message || 'Could not create Cashfree order',
      });
    }

    const sessionId = orderJson.payment_session_id;

    // 3. Request S2S UPI Intent deep links (GPay, PhonePe, Paytm, default)
    let links = {};
    try {
      const payRes = await fetch(`${baseUrl}/orders/sessions`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-api-version': CF_API_VERSION,
        },
        body: JSON.stringify({
          payment_session_id: sessionId,
          payment_method: {
            upi: {
              channel: 'link',
            },
          },
        }),
      });
      const payJson = await payRes.json();
      if (payRes.ok && payJson.data && payJson.data.payload) {
        links = payJson.data.payload;
      }
    } catch (sessErr) {
      console.warn('Non-fatal S2S UPI session fetch error:', sessErr?.message);
    }

    const actualOrderId = orderJson.order_id || orderId;
    const checkoutUrl = `${host}/api/cashfree-checkout?sessionId=${encodeURIComponent(sessionId)}&orderId=${encodeURIComponent(actualOrderId)}&amount=${meta.amountInr}&plan=${encodeURIComponent(meta.plan)}`;
    try {
      await recordOrderAttempt({
        orderId: actualOrderId,
        email,
        customerName: name,
        customerPhone: safePhone,
        plan: meta.plan,
        productTitle: `Slide Notes ${meta.title}`,
        amountInr: meta.amountInr,
        durationDays: meta.durationDays,
        source: 'cashfree',
        status: 'PENDING',
        checkoutUrl,
      });
    } catch (logErr) {
      console.warn('Could not log pending order:', logErr?.message);
    }

    return res.status(200).json({
      ok: true,
      orderId: actualOrderId,
      paymentSessionId: sessionId,
      checkoutUrl,
      amountInr: meta.amountInr,
      plan: meta.plan,
      links,
      ...(linkFallbackReason ? { linkFallbackReason } : {}),
    });
  } catch (err) {
    console.error('Cashfree create-order error:', err);
    return res.status(500).json({
      ok: false,
      error: 'Could not create checkout order',
    });
  }
};
