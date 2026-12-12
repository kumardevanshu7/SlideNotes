const {
  getCashfreeConfig,
  readRawBody,
  verifyCashfreeWebhookSignature,
} = require('./_firebase_admin');
const { processVerifiedCashfreeWebhook } = require('./_cashfree_helpers');

async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({
      ok: true,
      service: 'Slide Notes Cashfree Webhook',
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
      error: 'Cashfree webhook credentials are not configured',
    });
  }

  try {
    const rawBody = await readRawBody(req);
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

    let body;
    try {
      body = rawBody ? JSON.parse(rawBody) : {};
    } catch (_) {
      return res.status(400).json({ ok: false, error: 'Invalid JSON body' });
    }

    const result = await processVerifiedCashfreeWebhook(body);
    return res.status(result.httpStatus).json(result.body);
  } catch (err) {
    console.error('Cashfree webhook error:', err);
    return res.status(500).json({
      ok: false,
      error: 'Webhook processing failed',
    });
  }
}

handler.config = {
  api: {
    bodyParser: false,
  },
};

module.exports = handler;
