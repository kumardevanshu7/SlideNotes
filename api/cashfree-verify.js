const crypto = require('crypto');
const {
  admin,
  getDb,
  grantProEntitlement,
  revokeProEntitlement,
  resolvePlanMeta,
} = require('./_firebase_admin');

const ADMIN_EMAIL = 'kumardevanshu3001@gmail.com';

const CF_API_VERSION = '2023-08-01';
const ACTIVE_REFUND_STATES = new Set([
  'SUCCESS',
  'PENDING',
  'PENDING_APPROVAL',
  'ONHOLD',
]);

function getCashfreeBaseUrl() {
  const env = (process.env.CASHFREE_ENV || 'production').trim().toLowerCase();
  return env === 'sandbox' || env === 'test'
    ? 'https://sandbox.cashfree.com/pg'
    : 'https://api.cashfree.com/pg';
}

function verifyCashfreeWebhookSignature({ rawBody, timestamp, signature, secretKey }) {
  if (!timestamp || !signature || !secretKey || !rawBody) return false;
  try {
    const signedPayload = `${timestamp}${rawBody}`;
    const expected = crypto
      .createHmac('sha256', secretKey)
      .update(signedPayload)
      .digest('base64');
    return expected === signature;
  } catch (_) {
    return false;
  }
}

module.exports = async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({
      ok: true,
      service: 'Slide Notes Cashfree Verify & Webhook',
      status: 'ready',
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
  const rawBodyString = typeof req.body === 'string' ? req.body : JSON.stringify(body);
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch (_) {
      return res.status(400).json({ ok: false, error: 'Invalid JSON body' });
    }
  }

  // Case A: Cashfree Server-to-Server Webhook event (PG Order, Refund, or Payment Link)
  const webhookRefund = body && body.data && body.data.refund;
  const webhookOrderId =
    (body && body.data && body.data.order && body.data.order.order_id) ||
    (webhookRefund && webhookRefund.order_id) ||
    (body && body.data && body.data.link_id);
  if (webhookOrderId) {
    const cfSig = req.headers['x-webhook-signature'];
    const cfTs = req.headers['x-webhook-timestamp'];
    if (
      cfSig &&
      !verifyCashfreeWebhookSignature({
        rawBody: rawBodyString,
        timestamp: cfTs,
        signature: cfSig,
        secretKey,
      })
    ) {
      return res.status(401).json({ ok: false, error: 'Invalid webhook signature' });
    }
  }

  const baseUrl = getCashfreeBaseUrl();

  // Handle REFUND_STATUS_WEBHOOK directly (including initiated/pending/success refunds)
  if (
    webhookRefund &&
    ACTIVE_REFUND_STATES.has(
      String(webhookRefund.refund_status || '').toUpperCase()
    )
  ) {
    try {
      const revoked = await revokeProEntitlement({
        orderId: webhookRefund.order_id,
        refundId: webhookRefund.refund_id,
        refundAmount: webhookRefund.refund_amount,
      });
      return res.status(200).json({
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
        ...revoked,
      });
    } catch (err) {
      return res.status(500).json({
        ok: false,
        error: err.message || 'Could not revoke refunded Pro entitlement',
      });
    }
  }

  const orderId = String(body.orderId || body.order_id || body.link_id || webhookOrderId || '').trim();
  if (!orderId) {
    return res.status(400).json({ ok: false, error: 'Missing orderId' });
  }

  // Case B: Authenticated Admin marking a refund completed inside Slide Notes
  if (body.adminAction === 'mark_refunded') {
    try {
      const authHeader = String(req.headers.authorization || '');
      const idToken = authHeader.startsWith('Bearer ')
        ? authHeader.slice(7).trim()
        : '';
      if (!idToken) {
        return res.status(401).json({ ok: false, error: 'Missing admin token' });
      }
      // Ensure Firebase Admin app is initialized before verifying token
      getDb();
      const decoded = await admin.auth().verifyIdToken(idToken);
      const callerEmail = String(decoded.email || '').trim().toLowerCase();
      if (callerEmail !== ADMIN_EMAIL) {
        return res.status(403).json({ ok: false, error: 'Admin access required' });
      }

      const revoked = await revokeProEntitlement({
        email: body.email,
        orderId,
        refundId: body.refundId || `admin_ref_${Date.now()}`,
        refundAmount: body.amountInr,
      });

      const msg =
        String(body.adminMessage || '').trim() ||
        'Refund completed! Amount has been sent back to your UPI account and your Pro pass is now closed.';
      const nowIso = new Date().toISOString();
      await getDb()
        .collection('refund_requests')
        .doc(orderId.replace(/[^a-zA-Z0-9_-]/g, '_'))
        .set(
          {
            orderId,
            status: 'refunded',
            adminMessage: msg,
            refundedAt: nowIso,
          },
          { merge: true }
        );

      return res.status(200).json({
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
        ...revoked,
      });
    } catch (err) {
      return res.status(500).json({
        ok: false,
        error: err.message || 'Admin refund completion failed',
      });
    }
  }

  try {
    // Payment Links (`snl_...`) use GET /pg/links/{link_id}; PG Orders (`sn_...`) use GET /pg/orders/{order_id}
    if (orderId.startsWith('snl_')) {
      const linkRes = await fetch(`${baseUrl}/links/${encodeURIComponent(orderId)}`, {
        method: 'GET',
        headers: {
          'x-api-version': CF_API_VERSION,
          'x-client-id': appId,
          'x-client-secret': secretKey,
        },
      });
      const linkObj = await linkRes.json();
      if (!linkRes.ok) {
        return res.status(linkRes.status || 502).json({
          ok: false,
          paid: false,
          error: linkObj.message || 'Could not verify Cashfree payment link',
        });
      }

      const linkStatus = String(linkObj.link_status || '').toUpperCase();
      if (linkStatus !== 'PAID') {
        return res.status(200).json({
          ok: true,
          paid: false,
          orderStatus: linkStatus,
        });
      }

      const email = String(
        (linkObj.link_notes && linkObj.link_notes.email) ||
          (linkObj.customer_details && linkObj.customer_details.customer_email) ||
          ''
      )
        .trim()
        .toLowerCase();

      const meta = resolvePlanMeta({
        tierId: linkObj.link_notes && linkObj.link_notes.plan,
        amountInr: Number(linkObj.link_amount) || 0,
        hint: linkObj.link_purpose || '',
      });

      const granted = await grantProEntitlement({
        email,
        plan: meta.plan,
        durationDays: meta.durationDays,
        amountInr: Number(linkObj.link_amount) || meta.amountInr,
        orderId: linkObj.link_id || orderId,
        productTitle: `Slide Notes ${meta.title}`,
        source: 'cashfree',
      });

      return res.status(200).json({
        ok: true,
        paid: true,
        orderStatus: linkStatus,
        entitlement: granted,
      });
    }

    // Verify PG order status directly from Cashfree Orders API
    const cfRes = await fetch(`${baseUrl}/orders/${encodeURIComponent(orderId)}`, {
      method: 'GET',
      headers: {
        'x-api-version': CF_API_VERSION,
        'x-client-id': appId,
        'x-client-secret': secretKey,
      },
    });
    const order = await cfRes.json();

    if (!cfRes.ok) {
      return res.status(cfRes.status || 502).json({
        ok: false,
        paid: false,
        error: order.message || 'Could not verify Cashfree order',
      });
    }

    const orderStatus = String(order.order_status || '').toUpperCase();
    if (orderStatus !== 'PAID') {
      return res.status(200).json({
        ok: true,
        paid: false,
        orderStatus,
      });
    }

    const email = String(
      (order.order_tags && order.order_tags.email) ||
        (order.customer_details && order.customer_details.customer_email) ||
        ''
    )
      .trim()
      .toLowerCase();

    // Check if this PAID order has already been refunded on Cashfree
    try {
      const refRes = await fetch(
        `${baseUrl}/orders/${encodeURIComponent(orderId)}/refunds`,
        {
          method: 'GET',
          headers: {
            'x-api-version': CF_API_VERSION,
            'x-client-id': appId,
            'x-client-secret': secretKey,
          },
        }
      );
      if (refRes.ok) {
        const refunds = await refRes.json();
        const activeRefund = Array.isArray(refunds)
          ? refunds.find((r) =>
              ACTIVE_REFUND_STATES.has(
                String(r.refund_status || '').toUpperCase()
              )
            )
          : null;
        if (activeRefund) {
          await revokeProEntitlement({
            email,
            orderId: order.order_id || orderId,
            refundId: activeRefund.refund_id,
            refundAmount: activeRefund.refund_amount,
          });
          return res.status(200).json({
            ok: true,
            paid: false,
            refunded: true,
            orderStatus: 'REFUNDED',
          });
        }
      }
    } catch (_) {
      // Non-fatal: continue normal verification if refunds endpoint unavailable
    }

    const meta = resolvePlanMeta({
      tierId: order.order_tags && order.order_tags.plan,
      amountInr: Number(order.order_amount) || 0,
      hint: order.order_note || '',
    });

    const granted = await grantProEntitlement({
      email,
      plan: meta.plan,
      durationDays: meta.durationDays,
      amountInr: Number(order.order_amount) || meta.amountInr,
      orderId: order.order_id || orderId,
      productTitle: `Slide Notes ${meta.title}`,
      source: 'cashfree',
    });

    return res.status(200).json({
      ok: true,
      paid: true,
      orderStatus,
      entitlement: granted,
    });
  } catch (err) {
    console.error('Cashfree verify error:', err);
    return res.status(500).json({
      ok: false,
      paid: false,
      error: err.message || 'Internal server error',
    });
  }
};
