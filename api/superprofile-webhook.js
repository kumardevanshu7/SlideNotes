const admin = require('firebase-admin');

function getDb() {
  if (!admin.apps.length) {
    const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    if (!raw) {
      throw new Error('Missing FIREBASE_SERVICE_ACCOUNT_JSON env var');
    }
    const serviceAccount = JSON.parse(raw);
    admin.initializeApp({
      credential: admin.credential.cert(serviceAccount),
    });
  }
  return admin.firestore();
}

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

function resolvePlan({ productTitle, amountInr, explicitPlan }) {
  const hint = `${explicitPlan || ''} ${productTitle || ''}`.toLowerCase();
  if (hint.includes('annual') || hint.includes('year') || amountInr >= 250) {
    return { plan: 'annual', durationDays: 365 };
  }
  if (hint.includes('quarter') || hint.includes('3 month') || amountInr >= 150) {
    return { plan: 'quarterly', durationDays: 90 };
  }
  return { plan: 'monthly_30d', durationDays: 30 };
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

  const expectedSecret = (process.env.WEBHOOK_SECRET || '').trim();
  if (expectedSecret) {
    const providedSecret = String(
      req.query.secret ||
        req.headers['x-webhook-secret'] ||
        (req.body && req.body.secret) ||
        ''
    ).trim();
    if (providedSecret !== expectedSecret) {
      return res.status(401).json({ ok: false, error: 'Invalid webhook secret' });
    }
  }

  let body = req.body || {};
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch (_) {
      return res.status(400).json({ ok: false, error: 'Invalid JSON body' });
    }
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

  const statusRaw = String(
    pickFirst(body, ['status', 'payment_status', 'event', 'data.status'])
  )
    .trim()
    .toLowerCase();
  if (
    statusRaw &&
    (statusRaw.includes('fail') ||
      statusRaw.includes('cancel') ||
      statusRaw.includes('refund'))
  ) {
    return res.status(200).json({
      ok: true,
      ignored: true,
      reason: `Ignored non-success status: ${statusRaw}`,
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
  const orderId = String(
    pickFirst(body, ['order_id', 'orderId', 'payment_id', 'paymentId', 'id'])
  ).slice(0, 128);

  const { plan, durationDays } = resolvePlan({
    productTitle,
    amountInr,
    explicitPlan,
  });

  try {
    const db = getDb();
    const docRef = db.collection('pro_entitlements').doc(rawEmail);
    const now = new Date();

    await db.runTransaction(async (tx) => {
      const snap = await tx.get(docRef);
      let baseDate = now;
      if (snap.exists) {
        const prev = snap.data() || {};
        if (orderId && prev.lastOrderId === orderId) {
          // Idempotent retry: order already credited
          return;
        }
        const prevExp = prev.expiresAt ? new Date(prev.expiresAt) : null;
        if (prevExp && !Number.isNaN(prevExp.getTime()) && prevExp > now) {
          baseDate = prevExp;
        }
      }

      const expiresAt = new Date(
        baseDate.getTime() + durationDays * 24 * 60 * 60 * 1000
      );

      tx.set(
        docRef,
        {
          email: rawEmail,
          plan,
          status: 'active',
          amountInr: amountInr || (plan === 'annual' ? 269 : plan === 'quarterly' ? 199 : 9),
          durationDays,
          lastOrderId: orderId || null,
          productTitle: productTitle || `Slide Notes Pro (${plan})`,
          source: 'superprofile',
          grantedAt: now.toISOString(),
          expiresAt: expiresAt.toISOString(),
          updatedAt: now.toISOString(),
        },
        { merge: true }
      );
    });

    return res.status(200).json({
      ok: true,
      email: rawEmail,
      plan,
      durationDays,
    });
  } catch (err) {
    console.error('Webhook error:', err);
    return res.status(500).json({
      ok: false,
      error: err.message || 'Internal server error',
    });
  }
};
