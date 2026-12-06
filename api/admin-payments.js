const {
  admin,
  getDb,
  recordOrderAttempt,
  grantProEntitlement,
  revokeProEntitlement,
  resolvePlanMeta,
} = require('./_firebase_admin');

const ADMIN_EMAIL = 'kumardevanshu3001@gmail.com';
const CF_API_VERSION = '2023-08-01';
const FAILED_ORDER_STATES = new Set([
  'EXPIRED',
  'CANCELLED',
  'TERMINATED',
  'FAILED',
  'USER_DROPPED',
  'VOID',
]);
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

async function verifyAdminCaller(req) {
  const authHeader = String(req.headers.authorization || '');
  const idToken = authHeader.startsWith('Bearer ')
    ? authHeader.slice(7).trim()
    : '';
  if (!idToken) {
    const err = new Error('Missing Firebase Authorization token');
    err.statusCode = 401;
    throw err;
  }
  getDb();
  const decoded = await admin.auth().verifyIdToken(idToken);
  const email = String(decoded.email || '').trim().toLowerCase();
  if (email !== ADMIN_EMAIL) {
    const err = new Error('Admin access only');
    err.statusCode = 403;
    throw err;
  }
  return decoded;
}

async function syncOrderFromCashfree(orderId, existingTx = {}) {
  const appId = (process.env.CASHFREE_APP_ID || '').trim();
  const secretKey = (process.env.CASHFREE_SECRET_KEY || '').trim();
  if (!appId || !secretKey || !orderId) return null;

  const baseUrl = getCashfreeBaseUrl();
  const emailFallback = String(existingTx.email || '').trim().toLowerCase();

  try {
    if (orderId.startsWith('snl_')) {
      const linkRes = await fetch(`${baseUrl}/links/${encodeURIComponent(orderId)}`, {
        method: 'GET',
        headers: {
          'x-api-version': CF_API_VERSION,
          'x-client-id': appId,
          'x-client-secret': secretKey,
        },
      });
      if (!linkRes.ok) return null;
      const linkObj = await linkRes.json();
      const linkStatus = String(linkObj.link_status || '').toUpperCase();
      const email =
        String(
          (linkObj.link_notes && linkObj.link_notes.email) ||
            (linkObj.customer_details && linkObj.customer_details.customer_email) ||
            emailFallback
        )
          .trim()
          .toLowerCase();
      const meta = resolvePlanMeta({
        tierId: (linkObj.link_notes && linkObj.link_notes.plan) || existingTx.plan,
        amountInr: Number(linkObj.link_amount) || existingTx.amountInr || 0,
        hint: linkObj.link_purpose || existingTx.productTitle || '',
      });

      if (linkStatus === 'PAID') {
        await grantProEntitlement({
          email,
          plan: meta.plan,
          durationDays: meta.durationDays,
          amountInr: Number(linkObj.link_amount) || meta.amountInr,
          orderId,
          productTitle: `Slide Notes ${meta.title}`,
          source: 'cashfree',
        });
        return 'PAID';
      }
      const nextStatus = FAILED_ORDER_STATES.has(linkStatus)
        ? 'FAILED'
        : 'PENDING';
      await recordOrderAttempt({
        orderId,
        email,
        plan: meta.plan,
        productTitle: `Slide Notes ${meta.title}`,
        amountInr: Number(linkObj.link_amount) || meta.amountInr,
        durationDays: meta.durationDays,
        status: nextStatus,
        failureReason: nextStatus === 'FAILED' ? `Cashfree: ${linkStatus}` : null,
      });
      return nextStatus;
    }

    const cfRes = await fetch(`${baseUrl}/orders/${encodeURIComponent(orderId)}`, {
      method: 'GET',
      headers: {
        'x-api-version': CF_API_VERSION,
        'x-client-id': appId,
        'x-client-secret': secretKey,
      },
    });
    if (!cfRes.ok) return null;
    const order = await cfRes.json();
    const orderStatus = String(order.order_status || '').toUpperCase();
    const email =
      String(
        (order.order_tags && order.order_tags.email) ||
          (order.customer_details && order.customer_details.customer_email) ||
          emailFallback
      )
        .trim()
        .toLowerCase();
    const meta = resolvePlanMeta({
      tierId: (order.order_tags && order.order_tags.plan) || existingTx.plan,
      amountInr: Number(order.order_amount) || existingTx.amountInr || 0,
      hint: order.order_note || existingTx.productTitle || '',
    });

    if (orderStatus === 'PAID') {
      // Check refunds too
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
            orderId,
            refundId: activeRefund.refund_id,
            refundAmount: activeRefund.refund_amount,
          });
          return 'REFUNDED';
        }
      }
      await grantProEntitlement({
        email,
        plan: meta.plan,
        durationDays: meta.durationDays,
        amountInr: Number(order.order_amount) || meta.amountInr,
        orderId,
        productTitle: `Slide Notes ${meta.title}`,
        source: 'cashfree',
      });
      return 'PAID';
    }

    const nextStatus = FAILED_ORDER_STATES.has(orderStatus)
      ? 'FAILED'
      : 'PENDING';
    await recordOrderAttempt({
      orderId,
      email,
      plan: meta.plan,
      productTitle: `Slide Notes ${meta.title}`,
      amountInr: Number(order.order_amount) || meta.amountInr,
      durationDays: meta.durationDays,
      status: nextStatus,
      failureReason: nextStatus === 'FAILED' ? `Cashfree: ${orderStatus}` : null,
    });
    return nextStatus;
  } catch (_) {
    return null;
  }
}

module.exports = async function handler(req, res) {
  if (req.method !== 'GET' && req.method !== 'POST') {
    res.setHeader('Allow', 'GET, POST');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  try {
    await verifyAdminCaller(req);
  } catch (authErr) {
    return res
      .status(authErr.statusCode || 401)
      .json({ ok: false, error: authErr.message || 'Unauthorized' });
  }

  const db = getDb();
  let body = req.body || {};
  if (typeof body === 'string' && body.trim()) {
    try {
      body = JSON.parse(body);
    } catch (_) {
      body = {};
    }
  }

  try {
    // Handle admin web actions (accept refund, mark refunded, sync single order)
    if (req.method === 'POST' && body.action) {
      const action = String(body.action).trim();
      const orderId = String(body.orderId || '').trim();
      if (action === 'accept_refund' && orderId) {
        const cleanId = orderId.replace(/[^a-zA-Z0-9_-]/g, '_');
        const msg =
          String(body.adminMessage || '').trim() ||
          'Request accepted. Please wait 24 hours while we process your refund.';
        await db.collection('refund_requests').doc(cleanId).set(
          {
            orderId,
            status: 'accepted',
            adminMessage: msg,
            acceptedAt: new Date().toISOString(),
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'accepted' });
      }
      if (action === 'mark_refunded' && orderId) {
        const revoked = await revokeProEntitlement({
          email: body.email,
          orderId,
          refundId: body.refundId || `admin_ref_${Date.now()}`,
          refundAmount: body.amountInr,
        });
        const cleanId = orderId.replace(/[^a-zA-Z0-9_-]/g, '_');
        await db.collection('refund_requests').doc(cleanId).set(
          {
            orderId,
            status: 'refunded',
            adminMessage:
              String(body.adminMessage || '').trim() ||
              'Refund completed! Amount has been sent back to your UPI account and your Pro pass is now closed.',
            refundedAt: new Date().toISOString(),
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'REFUNDED', ...revoked });
      }
      if (action === 'sync_order' && orderId) {
        const cleanId = orderId.replace(/[^a-zA-Z0-9_-]/g, '_');
        const snap = await db.collection('payment_transactions').doc(cleanId).get();
        const status = await syncOrderFromCashfree(
          orderId,
          snap.exists ? snap.data() || {} : {}
        );
        return res.status(200).json({ ok: true, orderId, status });
      }
    }

    const shouldSyncPending =
      req.query?.sync === '1' ||
      (req.method === 'POST' && body.action === 'sync_pending');

    if (shouldSyncPending) {
      const txPreSnap = await db.collection('payment_transactions').get();
      const pendingDocs = txPreSnap.docs
        .map((d) => ({ id: d.id, ...d.data() }))
        .filter((d) => {
          const st = String(d.status || '').toUpperCase();
          return st === 'PENDING' || st === 'ACTIVE' || st === 'PAID';
        })
        .slice(0, 15);
      await Promise.all(
        pendingDocs.map((d) =>
          syncOrderFromCashfree(String(d.orderId || d.id), d)
        )
      );
    }

    const [txSnap, entSnap, refSnap, usersSnap] = await Promise.all([
      db.collection('payment_transactions').get(),
      db.collection('pro_entitlements').get(),
      db.collection('refund_requests').get(),
      db.collection('users').get(),
    ]);

    const txById = new Map();
    for (const d of txSnap.docs) {
      const data = d.data() || {};
      const orderId = String(data.orderId || d.id);
      const rawStatus = String(data.status || 'PAID').toUpperCase();
      let normalizedStatus = 'PAID';
      if (rawStatus === 'REFUNDED') normalizedStatus = 'REFUNDED';
      else if (FAILED_ORDER_STATES.has(rawStatus)) normalizedStatus = 'FAILED';
      else if (rawStatus === 'PENDING' || rawStatus === 'ACTIVE' || rawStatus === 'CREATED') {
        normalizedStatus = 'PENDING';
      }
      txById.set(orderId, {
        id: d.id,
        orderId,
        email: String(data.email || '').toLowerCase(),
        customerName: data.customerName || '',
        customerPhone: data.customerPhone || '',
        plan: data.plan || 'monthly_30d',
        productTitle: data.productTitle || 'Slide Notes Pro',
        amountInr: Number(data.amountInr) || 0,
        source: data.source || 'cashfree',
        status: normalizedStatus,
        rawStatus,
        paymentMethod: data.paymentMethod || 'UPI',
        cfPaymentId: data.cfPaymentId || '',
        refundId: data.refundId || '',
        refundAmount: data.refundAmount || null,
        failureReason: data.failureReason || '',
        createdAt: data.createdAt || data.paidAt || data.updatedAt || null,
        paidAt: data.paidAt || null,
        refundedAt: data.refundedAt || null,
        expiresAt: data.expiresAt || null,
        updatedAt: data.updatedAt || null,
      });
    }

    // Backfill older entitlements that predate payment_transactions logging
    for (const d of entSnap.docs) {
      const data = d.data() || {};
      const oid = String(data.lastOrderId || `legacy_${d.id}`);
      if (!txById.has(oid)) {
        const rawStatus = String(data.status || 'active').toLowerCase();
        txById.set(oid, {
          id: oid,
          orderId: oid,
          email: String(data.email || d.id).toLowerCase(),
          customerName: '',
          customerPhone: '',
          plan: data.plan || 'monthly_30d',
          productTitle: data.productTitle || 'Slide Notes Pro',
          amountInr: Number(data.amountInr) || 0,
          source: data.source || 'cashfree',
          status: rawStatus === 'refunded' ? 'REFUNDED' : 'PAID',
          rawStatus: rawStatus.toUpperCase(),
          paymentMethod: 'UPI',
          cfPaymentId: '',
          refundId: data.refundId || '',
          refundAmount: null,
          failureReason: '',
          createdAt: data.grantedAt || data.updatedAt || null,
          paidAt: data.grantedAt || null,
          refundedAt: data.refundedAt || null,
          expiresAt: data.expiresAt || null,
          updatedAt: data.updatedAt || null,
        });
      }
    }

    const transactions = Array.from(txById.values()).sort((a, b) => {
      const ta = Date.parse(a.createdAt || a.paidAt || a.updatedAt || '') || 0;
      const tb = Date.parse(b.createdAt || b.paidAt || b.updatedAt || '') || 0;
      return tb - ta;
    });

    const refundRequests = refSnap.docs
      .map((d) => ({ id: d.id, ...d.data() }))
      .sort((a, b) => (Date.parse(b.requestedAt || '') || 0) - (Date.parse(a.requestedAt || '') || 0));

    const users = usersSnap.docs
      .map((d) => ({ uid: d.id, ...d.data() }))
      .sort((a, b) => (Date.parse(b.updatedAt || '') || 0) - (Date.parse(a.updatedAt || '') || 0));

    let successCount = 0;
    let pendingCount = 0;
    let failedCount = 0;
    let refundedCount = 0;
    let netRevenueInr = 0;

    for (const t of transactions) {
      if (t.status === 'PAID') {
        successCount++;
        netRevenueInr += Number(t.amountInr) || 0;
      } else if (t.status === 'PENDING') {
        pendingCount++;
      } else if (t.status === 'FAILED') {
        failedCount++;
      } else if (t.status === 'REFUNDED') {
        refundedCount++;
      }
    }

    return res.status(200).json({
      ok: true,
      summary: {
        total: transactions.length,
        successCount,
        pendingCount,
        failedCount,
        refundedCount,
        netRevenueInr,
        usersCount: users.length,
        openRefundsCount: refundRequests.filter((r) => r.status !== 'refunded').length,
      },
      transactions,
      refundRequests,
      users,
    });
  } catch (err) {
    console.error('Admin payments API error:', err);
    return res.status(500).json({
      ok: false,
      error: err.message || 'Failed to load admin payments',
    });
  }
};
