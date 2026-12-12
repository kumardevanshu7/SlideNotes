const {
  getCashfreeConfig,
  readRawBody,
  verifyCashfreeWebhookSignature,
  verifyAdminCaller,
  completeAdminMarkRefunded,
} = require('./_firebase_admin');
const {
  verifyCashfreeOrderOrLink,
  processVerifiedCashfreeWebhook,
} = require('./_cashfree_helpers');

function looksLikeWebhookPayload(req, body) {
  if (req.headers['x-webhook-signature'] || req.headers['x-webhook-timestamp']) {
    return true;
  }
  if (!body || typeof body !== 'object') return false;
  const data = body.data;
  if (!data || typeof data !== 'object') return false;
  return Boolean(data.refund || data.link_id || data.order || data.payment);
}

async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({
      ok: true,
      service: 'Slide Notes Cashfree Verify',
      status: 'ready',
    });
  }

  if (req.method !== 'POST') {
    res.setHeader('Allow', 'GET, POST');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  const { appId, secretKey } = getCashfreeConfig();
  if (!appId || !secretKey) {
    return res.status(500).json({
      ok: false,
      error: 'Cashfree server credentials are not configured',
    });
  }

  let rawBody = '';
  let body = {};
  try {
    rawBody = await readRawBody(req);
    body = rawBody ? JSON.parse(rawBody) : {};
  } catch (_) {
    return res.status(400).json({ ok: false, error: 'Invalid JSON body' });
  }

  try {
    // Reject any unsigned or invalid webhook payloads targeting this legacy endpoint (fail closed)
    if (looksLikeWebhookPayload(req, body)) {
      const cfSig = req.headers['x-webhook-signature'];
      const cfTs = req.headers['x-webhook-timestamp'];
      if (
        !cfSig ||
        !cfTs ||
        !verifyCashfreeWebhookSignature({
          rawBody,
          timestamp: cfTs,
          signature: cfSig,
          secretKey,
        })
      ) {
        return res
          .status(401)
          .json({ ok: false, error: 'Invalid or missing webhook signature' });
      }
      const webhookResult = await processVerifiedCashfreeWebhook(body);
      return res.status(webhookResult.httpStatus).json(webhookResult.body);
    }

    const orderId = String(
      body.orderId || body.order_id || body.link_id || ''
    ).trim();
    if (!orderId) {
      return res.status(400).json({ ok: false, error: 'Missing orderId' });
    }

    // Authenticated Admin marking a refund completed inside Slide Notes
    if (body.adminAction === 'mark_refunded') {
      try {
        await verifyAdminCaller(req);
      } catch (authErr) {
        return res
          .status(authErr.statusCode || 401)
          .json({ ok: false, error: authErr.message || 'Unauthorized' });
      }

      const revoked = await completeAdminMarkRefunded({
        orderId,
        email: body.email,
        refundId: body.refundId || `admin_ref_${orderId}`,
        refundAmount: body.amountInr,
        adminMessage: body.adminMessage,
      });

      return res.status(200).json({
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
        ...revoked,
      });
    }

    const result = await verifyCashfreeOrderOrLink(orderId);
    return res.status(result.httpStatus).json(result.body);
  } catch (err) {
    console.error('Cashfree verify error:', err);
    return res.status(500).json({
      ok: false,
      paid: false,
      error: 'Verification failed',
    });
  }
}

handler.config = {
  api: {
    bodyParser: false,
  },
};

module.exports = handler;
