const {
  resolvePlanMeta,
  grantProEntitlement,
  revokeProEntitlement,
  timingSafeStringEqual,
} = require('./_firebase_admin');

const SUCCESS_STATUSES = new Set([
  'success',
  'paid',
  'completed',
  'captured',
  'succeeded',
  'payment.captured',
  'payment.succeeded',
  'order.paid',
  'payment_success',
  'order_paid',
]);

const REFUND_STATUSES = new Set([
  'refund',
  'refunded',
  'refund_success',
  'refund.processed',
  'payment.refunded',
]);

function pickFirst(obj, paths) {
  for (const path of paths) {
    const parts = path.split('.');
    let cur = obj;
    for (const part of parts) {
      if (cur && typeof cur === 'object' && part in cur) {
        cur = cur[part];
      } else {
        cur = undefined;
        break;
      }
    }
    if (cur !== undefined && cur !== null && String(cur).trim() !== '') {
      return cur;
    }
  }
  return '';
}

function parseAmountInr(raw) {
  if (typeof raw === 'number' && Number.isFinite(raw)) {
    return raw;
  }
  const cleaned = String(raw || '')
    .replace(/[^0-9.]/g, '')
    .trim();
  const parsed = Number.parseFloat(cleaned);
  return Number.isFinite(parsed) ? parsed : 0;
}

module.exports = async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({
      ok: true,
      service: 'Slide Notes SuperProfile Webhook',
      status: 'ready',
    });
  }

  if (req.method !== 'POST') {
    res.setHeader('Allow', 'GET, POST');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  // Fail closed when WEBHOOK_SECRET is not configured
  const expectedSecret = (process.env.WEBHOOK_SECRET || '').trim();
  if (!expectedSecret) {
    return res.status(500).json({
      ok: false,
      error: 'Webhook secret is not configured on server',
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

  const authHeader = String((req.headers && req.headers.authorization) || '');
  const bearerSecret = authHeader.startsWith('Bearer ')
    ? authHeader.slice(7).trim()
    : '';
  const providedSecret = String(
    (req.headers && req.headers['x-webhook-secret']) ||
      bearerSecret ||
      (body && body.secret) ||
      ''
  ).trim();

  if (!timingSafeStringEqual(providedSecret, expectedSecret)) {
    return res.status(401).json({ ok: false, error: 'Invalid webhook secret' });
  }

  const rawEmail = String(
    pickFirst(body, [
      'email',
      'buyer_email',
      'customer_email',
      'customerEmail',
      'userEmail',
      'customer.email',
      'buyer.email',
      'data.email',
      'data.customer.email',
      'payload.email',
    ])
  )
    .trim()
    .toLowerCase();

  if (!rawEmail || !rawEmail.includes('@') || rawEmail.length > 254) {
    return res.status(400).json({
      ok: false,
      error: 'Valid buyer email is required in webhook payload',
    });
  }

  const orderId = String(
    pickFirst(body, ['order_id', 'orderId', 'payment_id', 'paymentId', 'id'])
  )
    .trim()
    .slice(0, 128);
  if (!orderId) {
    return res.status(400).json({
      ok: false,
      error: 'orderId is required in webhook payload',
    });
  }

  const statusRaw = String(
    pickFirst(body, ['status', 'payment_status', 'event', 'data.status'])
  )
    .trim()
    .toLowerCase();

  try {
    if (REFUND_STATUSES.has(statusRaw) || statusRaw.includes('refund')) {
      const refundAmountRaw = parseAmountInr(
        pickFirst(body, ['refund_amount', 'refundAmount', 'amount', 'data.refund_amount'])
      );
      const refundId = String(
        pickFirst(body, ['refund_id', 'refundId', 'data.refund_id'])
      ).trim();
      const revoked = await revokeProEntitlement({
        email: rawEmail,
        orderId,
        refundId: refundId || `sp_ref_${orderId}`,
        refundAmount: refundAmountRaw > 0 ? refundAmountRaw : undefined,
      });
      return res.status(200).json({
        ok: true,
        refunded: true,
        ...revoked,
      });
    }

    if (!SUCCESS_STATUSES.has(statusRaw)) {
      return res.status(200).json({
        ok: true,
        ignored: true,
        reason: `Ignored non-success status: ${statusRaw || 'empty'}`,
      });
    }

    const amountInr = parseAmountInr(
      pickFirst(body, [
        'amount',
        'price',
        'total_amount',
        'paid_amount',
        'data.amount',
        'payment.amount',
      ])
    );
    const productTitle = String(
      pickFirst(body, [
        'product_name',
        'productTitle',
        'page_title',
        'title',
        'plan_name',
        'data.product_name',
      ])
    );
    const explicitPlan = String(pickFirst(body, ['plan', 'planId']));

    const meta = resolvePlanMeta({
      tierId: explicitPlan,
      amountInr,
      hint: productTitle,
    });

    const granted = await grantProEntitlement({
      email: rawEmail,
      plan: meta.plan,
      durationDays: meta.durationDays,
      amountInr: meta.amountInr,
      orderId,
      productTitle: productTitle || `Slide Notes ${meta.title}`,
      source: 'superprofile',
    });

    if (granted.refunded) {
      return res.status(200).json({
        ok: true,
        ignored: true,
        refunded: true,
        reason: 'Order already refunded',
      });
    }

    return res.status(200).json({
      ok: true,
      email: rawEmail,
      plan: meta.plan,
      durationDays: meta.durationDays,
      alreadyGranted: granted.alreadyGranted,
    });
  } catch (err) {
    console.error('SuperProfile webhook error:', err);
    return res.status(500).json({
      ok: false,
      error: 'Webhook processing failed',
    });
  }
};
