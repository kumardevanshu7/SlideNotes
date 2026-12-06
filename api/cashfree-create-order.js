const { resolvePlanMeta, recordOrderAttempt } = require('./_firebase_admin');

const CF_API_VERSION = '2023-08-01';

function getCashfreeBaseUrl() {
  const env = (process.env.CASHFREE_ENV || 'production').trim().toLowerCase();
  return env === 'sandbox' || env === 'test'
    ? 'https://sandbox.cashfree.com/pg'
    : 'https://api.cashfree.com/pg';
}

module.exports = async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({
      ok: true,
      service: 'Slide Notes Cashfree Order Creator',
      env: (process.env.CASHFREE_ENV || 'production').toLowerCase(),
    });
  }

  if (req.method !== 'POST') {
    res.setHeader('Allow', 'GET, POST');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  const appId = (process.env.CASHFREE_APP_ID || '').trim();
  const secretKey = (process.env.CASHFREE_SECRET_KEY || '').trim();
  if (!appId || !secretKey) {
    return res.status(500).json({
      ok: false,
      error: 'Missing CASHFREE_APP_ID or CASHFREE_SECRET_KEY on server',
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

  const email = String(body.email || '').trim().toLowerCase();
  const name = String(body.name || 'Slide Notes User').trim().slice(0, 80) || 'Slide Notes User';
  const uid = String(body.uid || '').trim().replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48) || 'user';
  const phone = String(body.phone || '9999999999').replace(/[^0-9]/g, '').slice(-10) || '9999999999';
  const tierId = String(body.tierId || 'monthly_30d').trim();

  if (!email || !email.includes('@') || email.length > 254) {
    return res.status(400).json({ ok: false, error: 'Valid Google email is required' });
  }

  const meta = resolvePlanMeta({ tierId });
  const linkId = `snl_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
  const orderId = `sn_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
  const baseUrl = getCashfreeBaseUrl();
  const host = req.headers.host ? `https://${req.headers.host}` : 'https://slidenotes.vercel.app';
  const safePhone = phone.length === 10 ? phone : '9999999999';

  let linkFallbackReason = null;
  try {
    // 1. Prefer Cashfree Payment Links API (hosted on payments.cashfree.com -> no domain whitelisting block!)
    try {
      const expiresAt = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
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
            notify_url: `${host}/api/cashfree-verify`,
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
      linkFallbackReason = (linkErr && linkErr.message) || 'Payment Link request failed';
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
          notify_url: `${host}/api/cashfree-verify`,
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

    // 2. Request S2S UPI Intent deep links (GPay, PhonePe, Paytm, default)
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
    } catch (_) {
      // Non-fatal: caller can still use hosted payment_link fallback if needed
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
      error: err.message || 'Internal server error',
    });
  }
};
