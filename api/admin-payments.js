const {
  PLANS,
  CF_API_VERSION,
  FAILED_ORDER_STATES,
  getDb,
  getCashfreeConfig,
  sanitizeDocId,
  resolvePlanMeta,
  verifyAdminCaller,
  revokeProEntitlement,
  completeAdminMarkRefunded,
} = require('./_firebase_admin');
const { verifyCashfreeOrderOrLink } = require('./_cashfree_helpers');

const IST_OFFSET_MS = 5.5 * 60 * 60 * 1000;

function toIstDayKey(tsMs) {
  return new Date(tsMs + IST_OFFSET_MS).toISOString().slice(0, 10);
}

function toIstDayLabel(tsMs) {
  const istDate = new Date(tsMs + IST_OFFSET_MS);
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  const dd = String(istDate.getUTCDate()).padStart(2, '0');
  const mon = months[istDate.getUTCMonth()];
  return `${dd} ${mon}`;
}

async function syncOrderFromCashfree(orderId) {
  if (!orderId) return { orderId, ok: false, error: 'Missing orderId' };
  try {
    const res = await verifyCashfreeOrderOrLink(orderId);
    const body = res.body || {};
    return {
      orderId,
      ok: Boolean(body.ok),
      status: body.refunded
        ? 'REFUNDED'
        : body.paid
        ? 'PAID'
        : body.orderStatus || 'UNKNOWN',
      ...(body.error ? { error: body.error } : {}),
    };
  } catch (err) {
    console.warn(`syncOrderFromCashfree failed for ${orderId}:`, err?.message);
    return {
      orderId,
      ok: false,
      error: err?.message || 'Sync error',
    };
  }
}

async function handleTriggerCashfreeRefund(db, body, orderId) {
  const { appId, secretKey, baseUrl } = getCashfreeConfig();
  if (!appId || !secretKey) {
    return { status: 500, payload: { ok: false, error: 'Missing Cashfree credentials' } };
  }

  const amount = Number(body.amountInr) || 0;
  if (!Number.isFinite(amount) || amount <= 0) {
    return { status: 400, payload: { ok: false, error: 'Valid refund amount required' } };
  }

  if (orderId.startsWith('snl_')) {
    return {
      status: 400,
      payload: {
        ok: false,
        error: 'Payment Link refunds must be initiated on Cashfree Dashboard, then click Mark Refunded.',
      },
    };
  }

  const cleanId = sanitizeDocId(orderId);
  const txRef = db.collection('payment_transactions').doc(cleanId);
  const reqRef = db.collection('refund_requests').doc(cleanId);

  let lockedInfo;
  try {
    lockedInfo = await db.runTransaction(async (tx) => {
      const [txSnap, reqSnap] = await Promise.all([tx.get(txRef), tx.get(reqRef)]);
      if (!txSnap.exists) {
        const err = new Error('Order transaction not found');
        err.statusCode = 404;
        throw err;
      }
      const txData = txSnap.data() || {};
      const txStatus = String(txData.status || '').toUpperCase();
      if (txStatus !== 'PAID') {
        const err = new Error(`Order is ${txStatus || 'not PAID'} and cannot be refunded`);
        err.statusCode = 409;
        throw err;
      }

      const txAmount = Number(txData.amountInr) || 0;
      const alreadyRefunded = Number(txData.refundAmount) || 0;
      const remaining = Math.max(0, txAmount - alreadyRefunded);
      if (txAmount > 0 && amount > remaining) {
        const err = new Error(`Refund amount ₹${amount} exceeds remaining ₹${remaining}`);
        err.statusCode = 400;
        throw err;
      }

      const reqData = reqSnap.exists ? reqSnap.data() || {} : {};
      const prevReqStatus = String(reqData.status || 'requested').toLowerCase();
      const processingTs = Date.parse(reqData.processingAt || '');
      const lockFresh =
        prevReqStatus === 'processing' &&
        !Number.isNaN(processingTs) &&
        Date.now() - processingTs < 2 * 60 * 1000;
      if (prevReqStatus === 'refunded' || lockFresh) {
        const err = new Error('Refund already processed or currently in progress');
        err.statusCode = 409;
        throw err;
      }

      const attemptNum = (Number(reqData.refundAttemptCount) || 0) + 1;
      const deterministicRefundId = `snref_${cleanId}_${attemptNum}`;
      const txEmail = String(txData.email || '').trim().toLowerCase();

      tx.set(
        reqRef,
        {
          orderId,
          ...(txEmail ? { email: txEmail } : {}),
          status: 'processing',
          prevStatusBeforeProcessing: prevReqStatus,
          refundAttemptCount: attemptNum,
          pendingRefundId: deterministicRefundId,
          processingAt: new Date().toISOString(),
        },
        { merge: true }
      );

      return {
        deterministicRefundId,
        txEmail,
        prevReqStatus,
      };
    });
  } catch (lockErr) {
    return {
      status: lockErr.statusCode || 409,
      payload: { ok: false, error: lockErr.message || 'Could not lock refund request' },
    };
  }

  const { deterministicRefundId, txEmail, prevReqStatus } = lockedInfo;

  let cfRefRes;
  let cfRefJson = {};
  try {
    cfRefRes = await fetch(
      `${baseUrl}/orders/${encodeURIComponent(orderId)}/refunds`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-api-version': CF_API_VERSION,
          'x-client-id': appId,
          'x-client-secret': secretKey,
        },
        body: JSON.stringify({
          refund_amount: amount,
          refund_id: deterministicRefundId,
          refund_note:
            String(body.adminMessage || '').trim() ||
            'Slide Notes 7-day customer refund',
        }),
      }
    );
    cfRefJson = await cfRefRes.json();
  } catch (netErr) {
    await reqRef
      .set({ status: prevReqStatus, updatedAt: new Date().toISOString() }, { merge: true })
      .catch((e) => console.warn('Could not revert refund lock:', e?.message));
    return {
      status: 502,
      payload: { ok: false, error: 'Could not reach Cashfree refund API' },
    };
  }

  if (!cfRefRes.ok) {
    await reqRef
      .set({ status: prevReqStatus, updatedAt: new Date().toISOString() }, { merge: true })
      .catch((e) => console.warn('Could not revert refund lock:', e?.message));
    return {
      status: cfRefRes.status || 502,
      payload: {
        ok: false,
        error: cfRefJson.message || 'Cashfree refund API rejected this request',
      },
    };
  }

  const finalRefundId = cfRefJson.refund_id || deterministicRefundId;

  // Cashfree refund succeeded; DB sync errors must NOT masquerade as failed refunds
  try {
    const revoked = await revokeProEntitlement(
      {
        email: txEmail,
        orderId,
        refundId: finalRefundId,
        refundAmount: amount,
      },
      db
    );

    await reqRef.set(
      {
        orderId,
        ...(txEmail ? { email: txEmail } : {}),
        status: revoked.partialRefund ? 'accepted' : 'refunded',
        refundId: finalRefundId,
        refundAmount: amount,
        adminMessage:
          String(body.adminMessage || '').trim() ||
          `Refund of ₹${amount} initiated via Cashfree (${finalRefundId}).`,
        refundedAt: new Date().toISOString(),
      },
      { merge: true }
    );

    return {
      status: 200,
      payload: {
        ok: true,
        status: revoked.partialRefund ? 'PARTIAL_REFUND' : 'REFUNDED',
        refundId: finalRefundId,
        ...revoked,
      },
    };
  } catch (dbErr) {
    console.error('Post-Cashfree refund DB sync failed:', dbErr);
    return {
      status: 200,
      payload: {
        ok: true,
        status: 'REFUND_INITIATED_DB_SYNC_WARNING',
        refundId: finalRefundId,
        warning:
          'Refund succeeded on Cashfree, but database update failed. Run Sync Order to reconcile.',
      },
    };
  }
}

async function buildDashboardPayload(db, queryLimit = 1000) {
  const limit = Math.min(Math.max(Number(queryLimit) || 1000, 1), 2000);
  const [txSnap, entSnap, refSnap, usersSnap] = await Promise.all([
    db.collection('payment_transactions').limit(limit).get(),
    db.collection('pro_entitlements').limit(limit).get(),
    db.collection('refund_requests').limit(limit).get(),
    db.collection('users').limit(limit).get(),
  ]);

  const users = usersSnap.docs
    .map((d) => {
      const u = d.data() || {};
      return {
        uid: d.id,
        email: String(u.email || '').trim().toLowerCase(),
        displayName: u.displayName || '',
        username: u.username || '',
        profession: u.profession || '',
        updatedAt: u.updatedAt || null,
        lastSyncAt: u.lastSyncAt || null,
      };
    })
    .sort(
      (a, b) =>
        (Date.parse(b.updatedAt || '') || 0) -
        (Date.parse(a.updatedAt || '') || 0)
    );

  const userByEmail = new Map();
  for (const u of users) {
    if (u.email) userByEmail.set(u.email, u);
  }

  const refundByOrder = new Map();
  const refundRequests = refSnap.docs
    .map((d) => {
      const data = d.data() || {};
      const em = String(data.email || '').trim().toLowerCase();
      const u = userByEmail.get(em) || {};
      const rec = {
        id: d.id,
        ...data,
        email: em,
        customerName: u.displayName || '',
        username: u.username || '',
        profession: u.profession || '',
      };
      if (rec.orderId) refundByOrder.set(String(rec.orderId), rec);
      return rec;
    })
    .sort(
      (a, b) =>
        (Date.parse(b.requestedAt || '') || 0) -
        (Date.parse(a.requestedAt || '') || 0)
    );

  const txById = new Map();
  for (const d of txSnap.docs) {
    const data = d.data() || {};
    const orderId = String(data.orderId || d.id);
    const email = String(data.email || '').trim().toLowerCase();
    const u = userByEmail.get(email) || {};
    const resolvedMeta = resolvePlanMeta({
      tierId: data.plan,
      amountInr: Number(data.amountInr) || 0,
      hint: data.productTitle || '',
    });
    const rawStatus = String(data.status || 'PAID').toUpperCase();
    let normalizedStatus = 'PAID';
    if (rawStatus === 'REFUNDED') normalizedStatus = 'REFUNDED';
    else if (FAILED_ORDER_STATES.has(rawStatus)) normalizedStatus = 'FAILED';
    else if (
      rawStatus === 'PENDING' ||
      rawStatus === 'ACTIVE' ||
      rawStatus === 'CREATED'
    ) {
      normalizedStatus = 'PENDING';
    }
    const createdAt =
      data.createdAt ||
      data.paidAt ||
      data.refundedAt ||
      data.updatedAt ||
      data.expiresAt ||
      null;
    txById.set(orderId, {
      id: d.id,
      orderId,
      email,
      customerName: data.customerName || u.displayName || '',
      username: u.username || '',
      profession: u.profession || '',
      customerPhone: data.customerPhone || '',
      plan: data.plan || resolvedMeta.plan,
      productTitle: data.productTitle || `Slide Notes ${resolvedMeta.title}`,
      amountInr: Number(data.amountInr) || resolvedMeta.amountInr,
      source: data.source || 'cashfree',
      status: normalizedStatus,
      rawStatus,
      paymentMethod: data.paymentMethod || 'UPI',
      cfPaymentId: data.cfPaymentId || '',
      refundId: data.refundId || '',
      refundAmount: data.refundAmount || null,
      failureReason: data.failureReason || '',
      createdAt,
      paidAt: data.paidAt || null,
      refundedAt: data.refundedAt || null,
      expiresAt: data.expiresAt || null,
      updatedAt: data.updatedAt || null,
      refundRequest: refundByOrder.get(orderId) || null,
    });
  }

  // Backfill older entitlements that predate payment_transactions logging
  for (const d of entSnap.docs) {
    const data = d.data() || {};
    const oid = String(data.lastOrderId || `legacy_${d.id}`);
    const email = String(data.email || d.id).trim().toLowerCase();
    const u = userByEmail.get(email) || {};
    const resolvedMeta = resolvePlanMeta({
      tierId: data.plan,
      amountInr: Number(data.amountInr) || 0,
      hint: data.productTitle || '',
    });
    if (!txById.has(oid)) {
      const rawStatus = String(data.status || 'active').toLowerCase();
      const createdAt =
        data.grantedAt ||
        data.refundedAt ||
        data.updatedAt ||
        data.expiresAt ||
        null;
      txById.set(oid, {
        id: oid,
        orderId: oid,
        email,
        customerName: u.displayName || '',
        username: u.username || '',
        profession: u.profession || '',
        customerPhone: '',
        plan: data.plan || resolvedMeta.plan,
        productTitle: data.productTitle || `Slide Notes ${resolvedMeta.title}`,
        amountInr: Number(data.amountInr) || resolvedMeta.amountInr,
        source: data.source || 'cashfree',
        status: rawStatus === 'refunded' ? 'REFUNDED' : 'PAID',
        rawStatus: rawStatus.toUpperCase(),
        paymentMethod: 'UPI',
        cfPaymentId: '',
        refundId: data.refundId || '',
        refundAmount: null,
        failureReason: '',
        createdAt,
        paidAt: data.grantedAt || null,
        refundedAt: data.refundedAt || null,
        expiresAt: data.expiresAt || null,
        updatedAt: data.updatedAt || null,
        refundRequest: refundByOrder.get(oid) || null,
      });
    }
  }

  const transactions = Array.from(txById.values()).sort((a, b) => {
    const ta =
      Date.parse(a.createdAt || a.paidAt || a.refundedAt || a.updatedAt || '') ||
      0;
    const tb =
      Date.parse(b.createdAt || b.paidAt || b.refundedAt || b.updatedAt || '') ||
      0;
    return tb - ta;
  });

  // O(transactions) grouping by email instead of O(users * transactions)
  const txsByEmail = new Map();
  for (const t of transactions) {
    if (!t.email) continue;
    let list = txsByEmail.get(t.email);
    if (!list) {
      list = [];
      txsByEmail.set(t.email, list);
    }
    list.push(t);
  }

  const entByEmail = new Map();
  for (const d of entSnap.docs) {
    const ed = d.data() || {};
    const em = String(ed.email || d.id).trim().toLowerCase();
    entByEmail.set(em, ed);
  }

  const nowMs = Date.now();
  const enrichedUsers = users.map((u) => {
    const ent = entByEmail.get(u.email);
    const userTxs = txsByEmail.get(u.email) || [];
    const totalSpentInr = userTxs
      .filter((t) => t.status === 'PAID')
      .reduce((acc, t) => acc + (Number(t.amountInr) || 0), 0);
    const isProActive =
      ent &&
      String(ent.status || '').toLowerCase() === 'active' &&
      (!ent.expiresAt || Date.parse(ent.expiresAt) > nowMs);
    return {
      ...u,
      proStatus: isProActive
        ? 'PRO_ACTIVE'
        : ent
        ? String(ent.status || 'INACTIVE').toUpperCase()
        : 'FREE',
      proPlan: ent ? ent.plan : null,
      expiresAt: ent ? ent.expiresAt : null,
      txCount: userTxs.length,
      totalSpentInr,
    };
  });

  let successCount = 0;
  let pendingCount = 0;
  let failedCount = 0;
  let refundedCount = 0;
  let netRevenueInr = 0;
  let refundedInr = 0;
  let pendingInr = 0;
  let failedInr = 0;

  const planMix = {
    monthly_30d: { label: PLANS.monthly_30d.label, paid: 0, total: 0, revenueInr: 0 },
    quarterly: { label: PLANS.quarterly.label, paid: 0, total: 0, revenueInr: 0 },
    annual: { label: PLANS.annual.label, paid: 0, total: 0, revenueInr: 0 },
  };

  const dailyMap = new Map();
  const dailyKeys = [];
  for (let i = 13; i >= 0; i--) {
    const tsMs = nowMs - i * 86400000;
    const k = toIstDayKey(tsMs);
    const label = toIstDayLabel(tsMs);
    dailyKeys.push(k);
    dailyMap.set(k, {
      day: k,
      label,
      paidCount: 0,
      paidInr: 0,
      refundedCount: 0,
      failedCount: 0,
      pendingCount: 0,
    });
  }

  for (const t of transactions) {
    const amt = Number(t.amountInr) || 0;
    const pmKey = planMix[t.plan] ? t.plan : 'monthly_30d';
    planMix[pmKey].total++;

    const ts = Date.parse(t.paidAt || t.createdAt || t.refundedAt || t.updatedAt || '');
    const dayBucket = !Number.isNaN(ts) ? dailyMap.get(toIstDayKey(ts)) : null;

    if (t.status === 'PAID') {
      successCount++;
      netRevenueInr += amt;
      planMix[pmKey].paid++;
      planMix[pmKey].revenueInr += amt;
      if (dayBucket) {
        dayBucket.paidCount++;
        dayBucket.paidInr += amt;
      }
    } else if (t.status === 'PENDING') {
      pendingCount++;
      pendingInr += amt;
      if (dayBucket) dayBucket.pendingCount++;
    } else if (t.status === 'FAILED') {
      failedCount++;
      failedInr += amt;
      if (dayBucket) dayBucket.failedCount++;
    } else if (t.status === 'REFUNDED') {
      refundedCount++;
      refundedInr += amt;
      if (dayBucket) dayBucket.refundedCount++;
    }
  }

  const attemptedCount = transactions.length;
  const paidOrRefunded = successCount + refundedCount;
  const conversionRatePct =
    attemptedCount > 0 ? Math.round((paidOrRefunded / attemptedCount) * 100) : 0;
  const refundRatePct =
    paidOrRefunded > 0 ? Math.round((refundedCount / paidOrRefunded) * 100) : 0;

  return {
    ok: true,
    summary: {
      total: transactions.length,
      successCount,
      pendingCount,
      failedCount,
      refundedCount,
      netRevenueInr,
      grossVolumeInr: netRevenueInr + refundedInr,
      refundedInr,
      pendingInr,
      failedInr,
      conversionRatePct,
      refundRatePct,
      usersCount: enrichedUsers.length,
      activeProUsersCount: enrichedUsers.filter(
        (u) => u.proStatus === 'PRO_ACTIVE'
      ).length,
      openRefundsCount: refundRequests.filter(
        (r) => r.status !== 'refunded' && r.status !== 'declined'
      ).length,
    },
    analytics: {
      planMix: Object.entries(planMix).map(([id, v]) => ({ id, ...v })),
      dailyTrend: dailyKeys.map((k) => dailyMap.get(k)),
    },
    transactions,
    refundRequests,
    users: enrichedUsers,
  };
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
      return res.status(400).json({ ok: false, error: 'Invalid JSON body' });
    }
  }

  try {
    let syncResults = null;

    if (req.method === 'POST' && body.action) {
      const action = String(body.action).trim();
      const orderId = String(body.orderId || '').trim();

      if (action === 'accept_refund' && orderId) {
        const cleanId = sanitizeDocId(orderId);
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

      if (action === 'update_refund_message' && orderId) {
        const cleanId = sanitizeDocId(orderId);
        const msg = String(body.adminMessage || '').trim();
        if (!msg) {
          return res
            .status(400)
            .json({ ok: false, error: 'Message cannot be empty' });
        }
        await db.collection('refund_requests').doc(cleanId).set(
          {
            orderId,
            ...(body.email
              ? { email: String(body.email).trim().toLowerCase() }
              : {}),
            adminMessage: msg,
            updatedAt: new Date().toISOString(),
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'replied' });
      }

      if (action === 'decline_refund' && orderId) {
        const cleanId = sanitizeDocId(orderId);
        const reqRef = db.collection('refund_requests').doc(cleanId);
        const existing = await reqRef.get();
        if (
          existing.exists &&
          String((existing.data() || {}).status || '').toLowerCase() === 'refunded'
        ) {
          return res.status(409).json({
            ok: false,
            error: 'Already refunded orders cannot be declined',
          });
        }
        const msg =
          String(body.adminMessage || '').trim() ||
          'Refund request could not be approved. Please contact support for details.';
        await reqRef.set(
          {
            orderId,
            status: 'declined',
            adminMessage: msg,
            updatedAt: new Date().toISOString(),
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'declined' });
      }

      if (action === 'trigger_cashfree_refund' && orderId) {
        const outcome = await handleTriggerCashfreeRefund(db, body, orderId);
        return res.status(outcome.status).json(outcome.payload);
      }

      if (action === 'mark_refunded' && orderId) {
        const revoked = await completeAdminMarkRefunded(
          {
            orderId,
            email: body.email,
            refundId: body.refundId || `admin_ref_${orderId}`,
            refundAmount: body.amountInr,
            adminMessage: body.adminMessage,
          },
          db
        );
        return res.status(200).json({ ok: true, status: 'REFUNDED', ...revoked });
      }

      if (action === 'sync_order' && orderId) {
        const result = await syncOrderFromCashfree(orderId);
        return res.status(200).json(result);
      }

      if (action === 'sync_pending') {
        const pendingSnap = await db
          .collection('payment_transactions')
          .where('status', '==', 'PENDING')
          .limit(50)
          .get();
        const pendingDocs = pendingSnap.docs
          .map((d) => ({ id: d.id, ...(d.data() || {}) }))
          .sort(
            (a, b) =>
              (Date.parse(b.updatedAt || b.createdAt || '') || 0) -
              (Date.parse(a.updatedAt || a.createdAt || '') || 0)
          )
          .slice(0, 15);
        syncResults = await Promise.all(
          pendingDocs.map((d) => syncOrderFromCashfree(String(d.orderId || d.id)))
        );
      }
    }

    const dashboard = await buildDashboardPayload(db, req.query && req.query.limit);
    return res.status(200).json({
      ...dashboard,
      ...(syncResults ? { syncResults } : {}),
    });
  } catch (err) {
    console.error('Admin payments API error:', err);
    return res.status(500).json({
      ok: false,
      error: 'Failed to load admin payments',
    });
  }
};
