const {
  PLANS,
  CF_API_VERSION,
  FAILED_ORDER_STATES,
  getDb,
  getCashfreeConfig,
  sanitizeDocId,
  resolvePlanMeta,
  normalizePricingConfig,
  getEffectivePricingConfig,
  formatPersonalizedMessage,
  verifyAdminCaller,
  fetchCashfreeLinkOrdersAndRefunds,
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

  const amount = Math.round((Number(body.amountInr) || 0) * 100) / 100;
  if (!Number.isFinite(amount) || amount <= 0) {
    return { status: 400, payload: { ok: false, error: 'Valid refund amount required' } };
  }

  const cleanId = sanitizeDocId(orderId);
  const txRef = db.collection('payment_transactions').doc(cleanId);
  const reqRef = db.collection('refund_requests').doc(cleanId);

  let resolvedCfOrderId = orderId;
  if (orderId.startsWith('snl_')) {
    const txPreSnap = await txRef.get();
    const preData = txPreSnap.exists ? txPreSnap.data() || {} : {};
    resolvedCfOrderId = preData.cfOrderId ? String(preData.cfOrderId).trim() : '';
    if (!resolvedCfOrderId) {
      try {
        const linkInfo = await fetchCashfreeLinkOrdersAndRefunds(orderId);
        resolvedCfOrderId = linkInfo.cfOrderId ? String(linkInfo.cfOrderId).trim() : '';
      } catch (lookupErr) {
        return {
          status: 502,
          payload: {
            ok: false,
            error: lookupErr.message || 'Could not resolve Cashfree order ID for this payment link',
          },
        };
      }
    }
    if (!resolvedCfOrderId) {
      return {
        status: 400,
        payload: {
          ok: false,
          error: 'No paid Cashfree order found for this payment link yet.',
        },
      };
    }
  }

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
      const txEmail = String(txData.email || reqData.email || '').trim().toLowerCase();
      const customerName = String(
        body.customerName || txData.customerName || reqData.customerName || ''
      ).trim();

      tx.set(
        reqRef,
        {
          orderId,
          ...(txEmail ? { email: txEmail } : {}),
          ...(txData.plan && !reqData.plan ? { plan: txData.plan } : {}),
          ...(txData.productTitle && !reqData.productTitle
            ? { productTitle: txData.productTitle }
            : {}),
          ...(txAmount && !reqData.amountInr ? { amountInr: txAmount } : {}),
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
        customerName,
        prevReqStatus,
      };
    });
  } catch (lockErr) {
    return {
      status: lockErr.statusCode || 409,
      payload: { ok: false, error: lockErr.message || 'Could not lock refund request' },
    };
  }

  const { deterministicRefundId, txEmail, customerName, prevReqStatus } = lockedInfo;
  const defaultRefundMsg = formatPersonalizedMessage(
    `Hi {name}, your refund of ₹${amount} has been sent! Please check your bank account and UPI app — it will reflect shortly.`,
    customerName
  );
  const rawIncomingMsg = String(body.adminMessage || '').trim();
  const resolvedRefundMsg = rawIncomingMsg
    ? formatPersonalizedMessage(rawIncomingMsg, customerName)
    : defaultRefundMsg;

  let cfRefRes;
  let cfRefJson = {};
  try {
    cfRefRes = await fetch(
      `${baseUrl}/orders/${encodeURIComponent(resolvedCfOrderId)}/refunds`,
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
          refund_note: resolvedRefundMsg.slice(0, 240),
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
    const detail = cfRefJson.code ? `${cfRefJson.message || 'Rejected'} (${cfRefJson.code})` : cfRefJson.message;
    return {
      status: cfRefRes.status || 502,
      payload: {
        ok: false,
        error: detail || 'Cashfree refund API rejected this request',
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

    const nowIso = new Date().toISOString();
    await reqRef.set(
      {
        orderId,
        ...(txEmail ? { email: txEmail } : {}),
        status: revoked.partialRefund ? 'accepted' : 'refunded',
        refundId: finalRefundId,
        cfOrderId: resolvedCfOrderId,
        refundStatus: cfRefJson.refund_status || 'PENDING',
        refundAmount: amount,
        adminMessage: resolvedRefundMsg,
        refundedAt: nowIso,
        updatedAt: nowIso,
      },
      { merge: true }
    );

    return {
      status: 200,
      payload: {
        ok: true,
        status: revoked.partialRefund ? 'PARTIAL_REFUND' : 'REFUNDED',
        refundId: finalRefundId,
        refundStatus: cfRefJson.refund_status || 'PENDING',
        adminMessage: resolvedRefundMsg,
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
  const [txSnap, entSnap, refSnap, usersSnap, giftSnap, pricing] =
    await Promise.all([
      db.collection('payment_transactions').limit(limit).get(),
      db.collection('pro_entitlements').limit(limit).get(),
      db.collection('refund_requests').limit(limit).get(),
      db.collection('users').limit(limit).get(),
      db
        .collection('pro_gift_tickets')
        .limit(500)
        .get()
        .catch(() => ({ docs: [] })),
      getEffectivePricingConfig(db),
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
  const refundRequestsRaw = refSnap.docs.map((d) => {
    const data = d.data() || {};
    const em = String(data.email || '').trim().toLowerCase();
    const u = userByEmail.get(em) || {};
    return {
      id: d.id,
      ...data,
      orderId: String(data.orderId || d.id),
      email: em,
      customerName: data.customerName || u.displayName || '',
      username: u.username || '',
      profession: u.profession || '',
    };
  });
  for (const rec of refundRequestsRaw) {
    if (rec.orderId) refundByOrder.set(rec.orderId, rec);
  }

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
      plans: pricing.plans,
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

  const refundRequests = refundRequestsRaw
    .map((rec) => {
      const linkedTx = txById.get(rec.orderId) || null;
      const mergedEmail = rec.email || (linkedTx ? linkedTx.email : '');
      const u = userByEmail.get(mergedEmail) || {};
      const resolvedMeta = resolvePlanMeta({
        tierId: rec.plan || (linkedTx ? linkedTx.plan : ''),
        amountInr: Number(rec.amountInr || (linkedTx ? linkedTx.amountInr : 0)) || 0,
        hint: rec.productTitle || (linkedTx ? linkedTx.productTitle : ''),
        plans: pricing.plans,
      });
      const enriched = {
        ...rec,
        email: mergedEmail,
        customerName:
          rec.customerName || (linkedTx ? linkedTx.customerName : '') || u.displayName || '',
        username: rec.username || u.username || '',
        profession: rec.profession || u.profession || '',
        plan: rec.plan || (linkedTx ? linkedTx.plan : resolvedMeta.plan),
        productTitle:
          rec.productTitle ||
          (linkedTx ? linkedTx.productTitle : '') ||
          `Slide Notes ${resolvedMeta.title}`,
        amountInr:
          Number(rec.amountInr) ||
          (linkedTx ? Number(linkedTx.amountInr) : 0) ||
          resolvedMeta.amountInr,
        reason:
          String(rec.reason || '').trim() || 'Requested within 7 days',
        requestedAt:
          rec.requestedAt ||
          rec.acceptedAt ||
          rec.updatedAt ||
          (linkedTx ? linkedTx.createdAt : null) ||
          null,
      };
      refundByOrder.set(enriched.orderId, enriched);
      if (linkedTx) {
        linkedTx.refundRequest = enriched;
      }
      return enriched;
    })
    .sort(
      (a, b) =>
        (Date.parse(b.requestedAt || '') || 0) -
        (Date.parse(a.requestedAt || '') || 0)
    );

  const planMix = {
    monthly_30d: {
      label: (pricing.plans.monthly_30d || PLANS.monthly_30d).label,
      paid: 0,
      total: 0,
      revenueInr: 0,
    },
    quarterly: {
      label: (pricing.plans.quarterly || PLANS.quarterly).label,
      paid: 0,
      total: 0,
      revenueInr: 0,
    },
    annual: {
      label: (pricing.plans.annual || PLANS.annual).label,
      paid: 0,
      total: 0,
      revenueInr: 0,
    },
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
    if (String(t.source || '').toLowerCase() === 'admin_gift') continue;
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

  const giftTickets = (giftSnap.docs || [])
    .map((d) => {
      const g = d.data() || {};
      const email = String(g.email || d.id || '').trim().toLowerCase();
      const matchedUser = userByEmail.get(email) || {};
      return {
        email,
        customerName: String(g.customerName || matchedUser.displayName || '').trim(),
        status: String(g.status || 'pending').trim().toLowerCase(),
        plan: String(g.plan || 'monthly_30d'),
        planTitle: String(g.planTitle || 'Slide Notes Pro Gift'),
        durationDays: Number(g.durationDays) || 30,
        note: String(g.note || '').trim(),
        orderId: String(g.orderId || '').trim(),
        activatedAt: g.activatedAt || null,
        activatedBy: g.activatedBy || null,
        claimedAt: g.claimedAt || null,
        deactivatedAt: g.deactivatedAt || null,
        updatedAt: g.updatedAt || g.activatedAt || null,
      };
    })
    .sort(
      (a, b) =>
        (Date.parse(b.updatedAt || b.activatedAt || '') || 0) -
        (Date.parse(a.updatedAt || a.activatedAt || '') || 0)
    );

  const paidTransactionsCount = transactions.filter(
    (t) => String(t.source || '').toLowerCase() !== 'admin_gift'
  ).length;
  const attemptedCount = paidTransactionsCount;
  const paidOrRefunded = successCount + refundedCount;
  const conversionRatePct =
    attemptedCount > 0 ? Math.round((paidOrRefunded / attemptedCount) * 100) : 0;
  const refundRatePct =
    paidOrRefunded > 0 ? Math.round((refundedCount / paidOrRefunded) * 100) : 0;

  return {
    ok: true,
    summary: {
      total: paidTransactionsCount,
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
      pendingGiftsCount: giftTickets.filter((g) => g.status === 'pending')
        .length,
    },
    analytics: {
      planMix: Object.entries(planMix).map(([id, v]) => ({ id, ...v })),
      dailyTrend: dailyKeys.map((k) => dailyMap.get(k)),
    },
    pricing,
    giftTickets,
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

  let adminDecoded = null;
  try {
    adminDecoded = await verifyAdminCaller(req);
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
        const reqRef = db.collection('refund_requests').doc(cleanId);
        const [reqSnap, txSnap] = await Promise.all([
          reqRef.get(),
          db.collection('payment_transactions').doc(cleanId).get(),
        ]);
        const existingReq = reqSnap.exists ? reqSnap.data() || {} : {};
        const existingTx = txSnap.exists ? txSnap.data() || {} : {};
        const resolvedName =
          String(
            body.customerName ||
              existingReq.customerName ||
              existingTx.customerName ||
              ''
          ).trim() || 'there';
        const defaultAcceptMsg = formatPersonalizedMessage(
          'Hi {name}, your refund request has been accepted! Please wait 24 hours while we process your refund.',
          resolvedName
        );
        const rawMsg = String(body.adminMessage || '').trim();
        const msg = rawMsg
          ? formatPersonalizedMessage(rawMsg, resolvedName)
          : defaultAcceptMsg;
        const nowIso = new Date().toISOString();
        await reqRef.set(
          {
            orderId,
            ...(existingTx.email && !existingReq.email
              ? { email: String(existingTx.email).trim().toLowerCase() }
              : {}),
            ...(existingTx.plan && !existingReq.plan ? { plan: existingTx.plan } : {}),
            ...(existingTx.productTitle && !existingReq.productTitle
              ? { productTitle: existingTx.productTitle }
              : {}),
            ...(existingTx.amountInr && !existingReq.amountInr
              ? { amountInr: existingTx.amountInr }
              : {}),
            ...(!existingReq.reason
              ? { reason: 'Requested within 7 days' }
              : {}),
            ...(!existingReq.requestedAt ? { requestedAt: nowIso } : {}),
            status: 'accepted',
            adminMessage: msg,
            acceptedAt: nowIso,
            updatedAt: nowIso,
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'accepted', adminMessage: msg });
      }

      if (action === 'update_refund_message' && orderId) {
        const cleanId = sanitizeDocId(orderId);
        const msg = String(body.adminMessage || '').trim();
        if (!msg) {
          return res
            .status(400)
            .json({ ok: false, error: 'Message cannot be empty' });
        }
        const reqRef = db.collection('refund_requests').doc(cleanId);
        const existing = await reqRef.get();
        const existingData = existing.exists ? existing.data() || {} : {};
        const resolvedName = String(
          body.customerName || existingData.customerName || ''
        ).trim();
        const nowIso = new Date().toISOString();
        await reqRef.set(
          {
            orderId,
            ...(body.email
              ? { email: String(body.email).trim().toLowerCase() }
              : {}),
            ...(!existingData.reason
              ? { reason: 'Admin update' }
              : {}),
            ...(!existingData.requestedAt ? { requestedAt: nowIso } : {}),
            adminMessage: formatPersonalizedMessage(msg, resolvedName),
            updatedAt: nowIso,
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'replied' });
      }

      if (action === 'decline_refund' && orderId) {
        const cleanId = sanitizeDocId(orderId);
        const reqRef = db.collection('refund_requests').doc(cleanId);
        const [existing, txSnap] = await Promise.all([
          reqRef.get(),
          db.collection('payment_transactions').doc(cleanId).get(),
        ]);
        const existingData = existing.exists ? existing.data() || {} : {};
        const txData = txSnap.exists ? txSnap.data() || {} : {};
        if (
          existing.exists &&
          String(existingData.status || '').toLowerCase() === 'refunded'
        ) {
          return res.status(409).json({
            ok: false,
            error: 'Already refunded orders cannot be declined',
          });
        }
        const resolvedName =
          String(
            body.customerName ||
              existingData.customerName ||
              txData.customerName ||
              ''
          ).trim() || 'there';
        const defaultDeclineMsg = formatPersonalizedMessage(
          'Hi {name}, your refund request could not be approved. Please contact support for details.',
          resolvedName
        );
        const rawMsg = String(body.adminMessage || '').trim();
        const msg = rawMsg
          ? formatPersonalizedMessage(rawMsg, resolvedName)
          : defaultDeclineMsg;
        const nowIso = new Date().toISOString();
        await reqRef.set(
          {
            orderId,
            ...(txData.email && !existingData.email
              ? { email: String(txData.email).trim().toLowerCase() }
              : {}),
            ...(!existingData.reason
              ? { reason: 'Requested within 7 days' }
              : {}),
            ...(!existingData.requestedAt ? { requestedAt: nowIso } : {}),
            status: 'declined',
            adminMessage: msg,
            updatedAt: nowIso,
          },
          { merge: true }
        );
        return res.status(200).json({ ok: true, status: 'declined', adminMessage: msg });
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
            customerName: body.customerName,
          },
          db
        );
        return res.status(200).json({ ok: true, status: 'REFUNDED', ...revoked });
      }

      if (action === 'delete_transaction' && orderId) {
        const cleanId = sanitizeDocId(orderId);
        const txRef = db.collection('payment_transactions').doc(cleanId);
        const txSnap = await txRef.get();
        if (!txSnap.exists) {
          return res.status(404).json({ ok: false, error: 'Transaction not found' });
        }
        const txData = txSnap.data() || {};
        const st = String(txData.status || '').toUpperCase();
        if (st === 'PAID' || st === 'REFUNDED') {
          return res.status(409).json({
            ok: false,
            error: `Cannot delete a ${st} ledger transaction.`,
          });
        }
        await txRef.delete();
        // Clean up any orphaned refund stub attached strictly to this non-paid order
        const reqRef = db.collection('refund_requests').doc(cleanId);
        const reqSnap = await reqRef.get().catch(() => null);
        if (
          reqSnap &&
          reqSnap.exists &&
          String((reqSnap.data() || {}).status || '').toLowerCase() !== 'refunded'
        ) {
          await reqRef.delete();
        }
        return res.status(200).json({ ok: true, deleted: cleanId });
      }

      if (action === 'cleanup_incomplete_orders') {
        const includeAllPending = Boolean(body.includeAllPending);
        const cutoffMs = Date.now() - 15 * 60 * 1000;
        const txSnap = await db.collection('payment_transactions').limit(500).get();
        let deletedCount = 0;
        for (const doc of txSnap.docs) {
          const d = doc.data() || {};
          const st = String(d.status || '').toUpperCase();
          if (st === 'PAID' || st === 'REFUNDED') continue;
          const isFailed = FAILED_ORDER_STATES.has(st) || st === 'FAILED';
          const ts = Date.parse(d.updatedAt || d.createdAt || '');
          const isOldPending =
            (st === 'PENDING' || st === 'ACTIVE' || st === 'CREATED') &&
            (includeAllPending || Number.isNaN(ts) || ts < cutoffMs);
          if (isFailed || isOldPending) {
            await doc.ref.delete();
            const reqRef = db.collection('refund_requests').doc(doc.id);
            const rSnap = await reqRef.get().catch(() => null);
            if (
              rSnap &&
              rSnap.exists &&
              String((rSnap.data() || {}).status || '').toLowerCase() !== 'refunded'
            ) {
              await reqRef.delete();
            }
            deletedCount++;
          }
        }
        return res.status(200).json({ ok: true, deletedCount });
      }

      if (action === 'update_pricing') {
        const nextPricing = normalizePricingConfig({
          ...(body.pricing && typeof body.pricing === 'object' ? body.pricing : body),
          updatedAt: new Date().toISOString(),
        });
        await db.collection('app_config').doc('pricing').set(nextPricing);
        return res.status(200).json({ ok: true, pricing: nextPricing });
      }

      if (action === 'activate_pro_gift') {
        const targetEmail = String(body.email || '').trim().toLowerCase();
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(targetEmail) || targetEmail.length > 254) {
          return res
            .status(400)
            .json({ ok: false, error: 'Please enter a valid user email address.' });
        }
        const rawPlan = String(body.plan || 'monthly_30d').trim();
        const planDefaults = {
          monthly_30d: { days: 30, title: '30-Day Pro Gift' },
          quarterly: { days: 90, title: 'Quarterly Pro Gift (3 Months)' },
          annual: { days: 365, title: 'Annual Pro Gift (1 Year)' },
          custom: { days: 30, title: 'Custom Pro Gift' },
        };
        const chosen = planDefaults[rawPlan] || planDefaults.monthly_30d;
        const parsedDays = Math.round(Number(body.durationDays));
        const durationDays =
          Number.isFinite(parsedDays) && parsedDays >= 1 && parsedDays <= 3650
            ? parsedDays
            : chosen.days;
        const planTitle = String(
          body.planTitle || (rawPlan === 'custom' ? `${durationDays}-Day Pro Gift` : chosen.title)
        )
          .trim()
          .slice(0, 80);
        const note = String(body.note || '')
          .trim()
          .slice(0, 240);
        const nowIso = new Date().toISOString();
        const orderId = `gift_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
        const ticket = {
          email: targetEmail,
          status: 'pending',
          plan: rawPlan === 'custom' ? 'monthly_30d' : rawPlan,
          planTitle,
          durationDays,
          note,
          orderId,
          activatedAt: nowIso,
          activatedBy: String(
            (adminDecoded && adminDecoded.email) || 'admin'
          )
            .trim()
            .toLowerCase(),
          claimedAt: null,
          claimedByUid: null,
          deactivatedAt: null,
          updatedAt: nowIso,
        };
        await db.collection('pro_gift_tickets').doc(targetEmail).set(ticket);
        return res.status(200).json({ ok: true, ticket });
      }

      if (action === 'deactivate_pro_gift') {
        const targetEmail = String(body.email || '').trim().toLowerCase();
        if (!targetEmail || !targetEmail.includes('@')) {
          return res.status(400).json({ ok: false, error: 'Missing valid email' });
        }
        const ticketRef = db.collection('pro_gift_tickets').doc(targetEmail);
        const snap = await ticketRef.get();
        if (!snap.exists) {
          return res.status(404).json({ ok: false, error: 'Pro gift ticket not found' });
        }
        const existing = snap.data() || {};
        const nowIso = new Date().toISOString();
        await ticketRef.set(
          {
            ...existing,
            email: targetEmail,
            status: 'deactivated',
            deactivatedAt: nowIso,
            updatedAt: nowIso,
          },
          { merge: true }
        );
        return res.status(200).json({
          ok: true,
          status: 'deactivated',
          email: targetEmail,
        });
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
