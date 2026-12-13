const crypto = require('crypto');
const admin = require('firebase-admin');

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

const PLANS = Object.freeze({
  monthly_30d: Object.freeze({
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    originalAmountInr: 29,
    title: '30-Day Pro Pass',
    durationLabel: '30 Days',
    footerLabel: 'Intro 30d',
    badgeText: '',
    label: '30 Days (₹9)',
  }),
  quarterly: Object.freeze({
    plan: 'quarterly',
    durationDays: 90,
    amountInr: 199,
    originalAmountInr: 249,
    title: 'Quarterly Pro (3 Months)',
    durationLabel: 'Quarterly',
    footerLabel: '3 Months',
    badgeText: '',
    label: 'Quarterly (₹199)',
  }),
  annual: Object.freeze({
    plan: 'annual',
    durationDays: 365,
    amountInr: 269,
    originalAmountInr: 499,
    title: 'Annual Pro (1 Year)',
    durationLabel: 'Annual',
    footerLabel: '12 Months',
    badgeText: 'Best Value',
    label: 'Annual (₹269)',
  }),
});

const DEFAULT_PRICING_CONFIG = Object.freeze({
  offerBannerEnabled: false,
  offerBannerText: '',
  highlightPlanId: 'annual',
  plans: PLANS,
});

function sanitizeIntPrice(v, fallback, min = 1, max = 99999) {
  const n = Math.round(Number(v));
  if (!Number.isFinite(n) || n < min || n > max) return fallback;
  return n;
}

function normalizePricingConfig(raw = {}) {
  const src = raw && typeof raw === 'object' ? raw : {};
  const rawPlans = src.plans && typeof src.plans === 'object' ? src.plans : {};
  const plans = {};
  for (const [id, def] of Object.entries(PLANS)) {
    const incoming =
      rawPlans[id] && typeof rawPlans[id] === 'object' ? rawPlans[id] : {};
    const amountInr = sanitizeIntPrice(incoming.amountInr, def.amountInr, 1, 99999);
    const origRaw = incoming.originalAmountInr;
    const originalAmountInr =
      origRaw != null && Number(origRaw) > amountInr
        ? sanitizeIntPrice(origRaw, amountInr, amountInr, 999999)
        : null;
    const durationDays = sanitizeIntPrice(
      incoming.durationDays,
      def.durationDays,
      1,
      3650
    );
    const durationLabel =
      String(incoming.durationLabel || def.durationLabel)
        .trim()
        .slice(0, 32) || def.durationLabel;
    const title =
      String(incoming.title || def.title)
        .trim()
        .slice(0, 60) || def.title;
    const footerLabel =
      String(incoming.footerLabel ?? def.footerLabel)
        .trim()
        .slice(0, 32) || def.footerLabel;
    const badgeText = String(
      incoming.badgeText !== undefined ? incoming.badgeText : def.badgeText
    )
      .trim()
      .slice(0, 28);
    plans[id] = {
      plan: id,
      durationDays,
      amountInr,
      originalAmountInr,
      title,
      durationLabel,
      footerLabel,
      badgeText,
      label: `${durationLabel} (₹${amountInr})`,
    };
  }
  const highlightRaw = String(src.highlightPlanId || 'annual').trim();
  return {
    offerBannerEnabled: Boolean(src.offerBannerEnabled),
    offerBannerText: String(src.offerBannerText || '').trim().slice(0, 140),
    highlightPlanId: Object.prototype.hasOwnProperty.call(plans, highlightRaw)
      ? highlightRaw
      : 'annual',
    updatedAt: src.updatedAt || null,
    plans,
  };
}

async function getEffectivePricingConfig(dbOverride = null) {
  try {
    const db = dbOverride || getDb();
    const snap = await db.collection('app_config').doc('pricing').get();
    if (snap && snap.exists) {
      return normalizePricingConfig(snap.data() || {});
    }
  } catch (err) {
    console.warn('Pricing config read fallback to defaults:', err?.message);
  }
  return normalizePricingConfig(DEFAULT_PRICING_CONFIG);
}

function formatPersonalizedMessage(template, customerName = '') {
  const cleanName = String(customerName || '').trim();
  const firstName = cleanName ? cleanName.split(/\s+/)[0] : 'there';
  return String(template || '')
    .replace(/\{firstName\}/gi, firstName)
    .replace(/\{name\}/gi, cleanName || 'there');
}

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

function getAdminEmails() {
  const configured = String(process.env.ADMIN_EMAILS || '').trim();
  if (!configured) {
    return ['kumardevanshu3001@gmail.com'];
  }
  return configured
    .split(',')
    .map((e) => e.trim().toLowerCase())
    .filter(Boolean);
}

function getAppBaseUrl() {
  const configured = String(process.env.APP_BASE_URL || '').trim().replace(/\/+$/, '');
  if (configured && /^https:\/\/[a-zA-Z0-9.-]+(:\d+)?$/.test(configured)) {
    return configured;
  }
  return 'https://slidenotes.vercel.app';
}

function getCashfreeConfig() {
  const appId = (process.env.CASHFREE_APP_ID || '').trim();
  const secretKey = (process.env.CASHFREE_SECRET_KEY || '').trim();
  const env = (process.env.CASHFREE_ENV || 'production').trim().toLowerCase();
  const baseUrl =
    env === 'sandbox' || env === 'test'
      ? 'https://sandbox.cashfree.com/pg'
      : 'https://api.cashfree.com/pg';
  return { appId, secretKey, env, baseUrl };
}

function isValidTierId(tierId) {
  return Object.prototype.hasOwnProperty.call(PLANS, String(tierId || '').trim());
}

function resolvePlanMeta({ tierId, amountInr = 0, hint = '', plans = PLANS }) {
  const activePlans = plans && typeof plans === 'object' ? plans : PLANS;
  const direct = String(tierId || '').trim();
  if (Object.prototype.hasOwnProperty.call(activePlans, direct)) {
    return { ...activePlans[direct] };
  }
  const key = `${tierId || ''} ${hint || ''}`.toLowerCase();
  if (key.includes('annual') || key.includes('year') || amountInr >= 250) {
    return { ...(activePlans.annual || PLANS.annual) };
  }
  if (key.includes('quarter') || key.includes('3 month') || amountInr >= 150) {
    return { ...(activePlans.quarterly || PLANS.quarterly) };
  }
  return { ...(activePlans.monthly_30d || PLANS.monthly_30d) };
}

function sanitizeDocId(id) {
  return String(id || '').replace(/[^a-zA-Z0-9_-]/g, '_');
}

function timingSafeStringEqual(a, b) {
  const strA = String(a || '');
  const strB = String(b || '');
  if (!strA || !strB) return false;
  const bufA = Buffer.from(strA, 'utf8');
  const bufB = Buffer.from(strB, 'utf8');
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

/**
 * Reads the exact raw body bytes from an IncomingMessage when bodyParser is disabled,
 * or falls back to req.rawBody / req.body in test harnesses.
 */
async function readRawBody(req) {
  if (typeof req.rawBody === 'string') return req.rawBody;
  if (Buffer.isBuffer(req.rawBody)) return req.rawBody.toString('utf8');
  if (typeof req.body === 'string') return req.body;
  if (Buffer.isBuffer(req.body)) return req.body.toString('utf8');

  if (req && typeof req.on === 'function' && !req.readableEnded && req.body === undefined) {
    const chunks = [];
    for await (const chunk of req) {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    }
    return Buffer.concat(chunks).toString('utf8');
  }

  if (req.body && typeof req.body === 'object') {
    return JSON.stringify(req.body);
  }
  return '';
}

function verifyCashfreeWebhookSignature({
  rawBody,
  timestamp,
  signature,
  secretKey,
  maxAgeSeconds = 300,
  nowMs = Date.now(),
}) {
  if (!timestamp || !signature || !secretKey || !rawBody) return false;
  const tsNum = Number(timestamp);
  if (!Number.isFinite(tsNum)) return false;
  // Cashfree sends x-webhook-timestamp in milliseconds (or seconds in older SDKs)
  const tsMs = tsNum < 1e12 ? tsNum * 1000 : tsNum;
  if (Math.abs(nowMs - tsMs) > maxAgeSeconds * 1000) {
    return false;
  }
  try {
    const signedPayload = `${timestamp}${rawBody}`;
    const expected = crypto
      .createHmac('sha256', secretKey)
      .update(signedPayload)
      .digest('base64');
    return timingSafeStringEqual(expected, String(signature).trim());
  } catch (err) {
    console.warn('Webhook signature verification error:', err?.message);
    return false;
  }
}

async function verifyAdminCaller(req) {
  const authHeader = String((req.headers && req.headers.authorization) || '');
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
  if (decoded.email_verified !== true || !getAdminEmails().includes(email)) {
    const err = new Error('Admin access required');
    err.statusCode = 403;
    throw err;
  }
  return decoded;
}

async function verifyOptionalUserToken(req) {
  const authHeader = String((req.headers && req.headers.authorization) || '');
  if (!authHeader) return null;
  const idToken = authHeader.startsWith('Bearer ')
    ? authHeader.slice(7).trim()
    : '';
  if (!idToken) {
    const err = new Error('Invalid Authorization header');
    err.statusCode = 401;
    throw err;
  }
  getDb();
  const decoded = await admin.auth().verifyIdToken(idToken);
  if (decoded.email_verified !== true || !decoded.email) {
    const err = new Error('Verified email required');
    err.statusCode = 403;
    throw err;
  }
  return decoded;
}

/**
 * Fetches refunds for a Cashfree PG order. Fails closed (throws) if Cashfree cannot be reached
 * or returns a non-OK status so refunded orders are never mistakenly granted.
 */
async function fetchCashfreeOrderRefunds(orderId) {
  const { appId, secretKey, baseUrl } = getCashfreeConfig();
  if (!appId || !secretKey) {
    throw new Error('Missing Cashfree credentials');
  }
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
  if (!refRes.ok) {
    throw new Error(`Cashfree refunds lookup failed (${refRes.status})`);
  }
  const refunds = await refRes.json();
  const activeRefund = Array.isArray(refunds)
    ? refunds.find((r) =>
        ACTIVE_REFUND_STATES.has(String(r.refund_status || '').toUpperCase())
      ) || null
    : null;
  return { refunds: Array.isArray(refunds) ? refunds : [], activeRefund };
}

/**
 * Fetches linked orders for a Cashfree Payment Link (`snl_...`) and checks their refunds.
 * Fails closed (throws) if Cashfree orders or refunds endpoints fail.
 */
async function fetchCashfreeLinkOrdersAndRefunds(linkId) {
  const { appId, secretKey, baseUrl } = getCashfreeConfig();
  if (!appId || !secretKey) {
    throw new Error('Missing Cashfree credentials');
  }
  const loRes = await fetch(
    `${baseUrl}/links/${encodeURIComponent(linkId)}/orders`,
    {
      method: 'GET',
      headers: {
        'x-api-version': CF_API_VERSION,
        'x-client-id': appId,
        'x-client-secret': secretKey,
      },
    }
  );
  if (!loRes.ok) {
    throw new Error(`Cashfree link orders lookup failed (${loRes.status})`);
  }
  const loList = await loRes.json();
  const orders = Array.isArray(loList) ? loList : [];
  const linkedPaidOrder =
    orders.find((o) => String(o.order_status || '').toUpperCase() === 'PAID') ||
    null;

  let activeRefund = null;
  if (linkedPaidOrder && linkedPaidOrder.order_id) {
    const refCheck = await fetchCashfreeOrderRefunds(linkedPaidOrder.order_id);
    activeRefund = refCheck.activeRefund;
  }

  return {
    orders,
    linkedPaidOrder,
    cfOrderId: linkedPaidOrder ? linkedPaidOrder.order_id : null,
    activeRefund,
  };
}

async function recordOrderAttempt({
  orderId,
  email,
  customerName,
  customerPhone,
  plan,
  productTitle,
  amountInr,
  durationDays,
  source = 'cashfree',
  status = 'PENDING',
  paymentMethod = null,
  cfPaymentId = null,
  cfOrderId = null,
  failureReason = null,
  checkoutUrl = null,
}, dbOverride = null) {
  if (!orderId) return null;
  const db = dbOverride || getDb();
  const cleanTxId = sanitizeDocId(orderId);
  const nowIso = new Date().toISOString();
  const txRef = db.collection('payment_transactions').doc(cleanTxId);
  let resultPayload = null;

  await db.runTransaction(async (tx) => {
    const existing = await tx.get(txRef);
    const prev = existing.exists ? existing.data() || {} : {};
    const prevStatus = String(prev.status || '').toUpperCase();

    // Never downgrade an already PAID or REFUNDED transaction back to PENDING/FAILED
    const normalizedIncoming = String(status || 'PENDING').toUpperCase();
    const finalStatus =
      prevStatus === 'REFUNDED'
        ? 'REFUNDED'
        : prevStatus === 'PAID' && normalizedIncoming !== 'REFUNDED'
        ? 'PAID'
        : normalizedIncoming;

    const emailLower = String(email || prev.email || '').trim().toLowerCase();
    resultPayload = {
      orderId: String(orderId),
      ...(emailLower ? { email: emailLower } : {}),
      ...(customerName || prev.customerName
        ? { customerName: String(customerName || prev.customerName).slice(0, 120) }
        : {}),
      ...(customerPhone || prev.customerPhone
        ? { customerPhone: String(customerPhone || prev.customerPhone).slice(0, 20) }
        : {}),
      ...(plan || prev.plan ? { plan: plan || prev.plan } : {}),
      ...(productTitle || prev.productTitle
        ? { productTitle: productTitle || prev.productTitle }
        : {}),
      ...(amountInr != null ? { amountInr } : {}),
      ...(durationDays != null ? { durationDays } : {}),
      source: prev.source || source,
      status: finalStatus,
      ...(paymentMethod ? { paymentMethod: String(paymentMethod).slice(0, 80) } : {}),
      ...(cfPaymentId ? { cfPaymentId: String(cfPaymentId).slice(0, 100) } : {}),
      ...(cfOrderId ? { cfOrderId: String(cfOrderId).slice(0, 100) } : {}),
      ...(failureReason && finalStatus === 'FAILED'
        ? { failureReason: String(failureReason).slice(0, 200) }
        : {}),
      ...(checkoutUrl && !prev.checkoutUrl ? { checkoutUrl } : {}),
      createdAt: prev.createdAt || prev.paidAt || nowIso,
      updatedAt: nowIso,
    };

    tx.set(txRef, resultPayload, { merge: true });
  });

  return resultPayload;
}

async function grantProEntitlement({
  email,
  plan,
  durationDays,
  amountInr,
  orderId,
  productTitle,
  source = 'cashfree',
  paymentMethod = null,
  cfPaymentId = null,
  cfOrderId = null,
}, dbOverride = null) {
  const emailLower = String(email || '').trim().toLowerCase();
  if (!emailLower || !emailLower.includes('@') || emailLower.length > 254) {
    throw new Error('Invalid buyer email');
  }
  const cleanOrderId = String(orderId || '').trim();
  if (!cleanOrderId) {
    throw new Error('Missing orderId for entitlement grant');
  }

  const db = dbOverride || getDb();
  const docRef = db.collection('pro_entitlements').doc(emailLower);
  const now = new Date();
  const txDocId = sanitizeDocId(cleanOrderId);
  const txRef = db.collection('payment_transactions').doc(txDocId);

  let outcome = {
    email: emailLower,
    plan,
    durationDays,
    expiresAt: null,
    refunded: false,
    alreadyGranted: false,
  };

  await db.runTransaction(async (tx) => {
    const [snap, prevTxSnap] = await Promise.all([
      tx.get(docRef),
      tx.get(txRef),
    ]);
    const prev = snap.exists ? snap.data() || {} : {};
    const prevTx = prevTxSnap.exists ? prevTxSnap.data() || {} : {};
    const prevTxStatus = String(prevTx.status || '').toUpperCase();

    // Never re-grant a refunded transaction
    if (prevTxStatus === 'REFUNDED') {
      outcome = {
        ...outcome,
        refunded: true,
        expiresAt: snap.exists ? prev.expiresAt || null : null,
      };
      return;
    }

    // Strict per-order idempotency independent of lastOrderId or snap.exists
    if (prevTxStatus === 'PAID') {
      outcome = {
        ...outcome,
        alreadyGranted: true,
        expiresAt: snap.exists
          ? prev.expiresAt || prevTx.expiresAt || null
          : prevTx.expiresAt || null,
      };
      return;
    }

    let baseDate = now;
    if (snap.exists) {
      const prevExp = prev.expiresAt ? new Date(prev.expiresAt) : null;
      if (prevExp && !Number.isNaN(prevExp.getTime()) && prevExp > now) {
        baseDate = prevExp;
      }
    }

    const expiresAt = new Date(
      baseDate.getTime() + durationDays * 24 * 60 * 60 * 1000
    );
    const finalExpiryIso = expiresAt.toISOString();
    const nowIso = now.toISOString();
    outcome.expiresAt = finalExpiryIso;

    const deleteField =
      admin.firestore && admin.firestore.FieldValue
        ? admin.firestore.FieldValue.delete()
        : undefined;

    const entPayload = {
      email: emailLower,
      plan,
      status: 'active',
      amountInr,
      durationDays,
      lastOrderId: cleanOrderId,
      productTitle: productTitle || `Slide Notes Pro (${plan})`,
      source,
      grantedAt: (snap.exists && prev.grantedAt) || nowIso,
      expiresAt: finalExpiryIso,
      updatedAt: nowIso,
    };
    if (deleteField !== undefined) {
      entPayload.refundId = deleteField;
      entPayload.refundedAt = deleteField;
    }

    tx.set(docRef, entPayload, { merge: true });

    tx.set(
      txRef,
      {
        orderId: cleanOrderId,
        email: emailLower,
        plan,
        productTitle: productTitle || `Slide Notes Pro (${plan})`,
        amountInr,
        durationDays,
        source,
        status: 'PAID',
        ...(paymentMethod ? { paymentMethod } : {}),
        ...(cfPaymentId ? { cfPaymentId } : {}),
        ...(cfOrderId ? { cfOrderId } : {}),
        createdAt: prevTx.createdAt || nowIso,
        paidAt: prevTx.paidAt || nowIso,
        updatedAt: nowIso,
        expiresAt: finalExpiryIso,
      },
      { merge: true }
    );
  });

  return outcome;
}

async function resolveTransactionRefForRevoke(db, orderId) {
  if (!orderId) return null;
  const cleanTxId = sanitizeDocId(orderId);
  const directRef = db.collection('payment_transactions').doc(cleanTxId);
  const directSnap = await directRef.get();
  if (directSnap.exists) {
    return { ref: directRef, snap: directSnap };
  }
  // If webhook carried Cashfree's underlying order_id for a Payment Link (`snl_...`)
  if (!String(orderId).startsWith('snl_')) {
    const byCfOrder = await db
      .collection('payment_transactions')
      .where('cfOrderId', '==', String(orderId))
      .limit(1)
      .get();
    if (!byCfOrder.empty) {
      const doc = byCfOrder.docs[0];
      return { ref: doc.ref, snap: doc };
    }
  }
  return { ref: directRef, snap: directSnap };
}

async function revokeProEntitlement({
  email,
  orderId,
  refundId,
  refundAmount,
}, dbOverride = null) {
  const db = dbOverride || getDb();
  const now = new Date();
  const nowIso = now.toISOString();
  const callerEmailLower = String(email || '').trim().toLowerCase();

  let txRef = null;
  let preTxData = null;
  let resolvedOrderId = orderId ? String(orderId).trim() : '';

  if (resolvedOrderId) {
    const resolved = await resolveTransactionRefForRevoke(db, resolvedOrderId);
    if (resolved) {
      txRef = resolved.ref;
      if (resolved.snap.exists) {
        preTxData = resolved.snap.data() || {};
        if (preTxData.orderId) {
          resolvedOrderId = String(preTxData.orderId);
        }
      }
    }
  }

  // Prefer the transaction's authoritative buyer email over caller-supplied email
  let emailLower = String((preTxData && preTxData.email) || callerEmailLower || '')
    .trim()
    .toLowerCase();

  if (!emailLower && resolvedOrderId) {
    const entMatches = await db
      .collection('pro_entitlements')
      .where('lastOrderId', '==', resolvedOrderId)
      .limit(1)
      .get();
    if (!entMatches.empty) {
      emailLower = entMatches.docs[0].id;
    }
  }

  let result = {
    revoked: false,
    partialRefund: false,
    alreadyRefunded: false,
    email: emailLower || null,
    orderId: resolvedOrderId || null,
  };

  const entRef = emailLower
    ? db.collection('pro_entitlements').doc(emailLower)
    : null;

  await db.runTransaction(async (tx) => {
    const [txSnap, entSnap] = await Promise.all([
      txRef ? tx.get(txRef) : Promise.resolve(null),
      entRef ? tx.get(entRef) : Promise.resolve(null),
    ]);

    const prevTx = txSnap && txSnap.exists ? txSnap.data() || {} : {};
    const prevEnt = entSnap && entSnap.exists ? entSnap.data() || {} : {};
    const prevTxStatus = String(prevTx.status || '').toUpperCase();

    if (prevTxStatus === 'REFUNDED') {
      result.alreadyRefunded = true;
      return;
    }

    const txAmount = Number(prevTx.amountInr) || 0;
    const incomingRefundAmt =
      refundAmount != null && Number.isFinite(Number(refundAmount))
        ? Number(refundAmount)
        : null;
    const prevRefundedAmt = Number(prevTx.refundAmount) || 0;
    const totalRefundedAmt =
      incomingRefundAmt != null ? Math.max(incomingRefundAmt, prevRefundedAmt) : txAmount;

    const isPartialRefund =
      incomingRefundAmt != null &&
      txAmount > 0 &&
      totalRefundedAmt > 0 &&
      totalRefundedAmt < txAmount;

    if (txRef) {
      if (isPartialRefund) {
        tx.set(
          txRef,
          {
            orderId: resolvedOrderId,
            ...(emailLower ? { email: emailLower } : {}),
            refundId: refundId || prevTx.refundId || null,
            refundAmount: totalRefundedAmt,
            updatedAt: nowIso,
          },
          { merge: true }
        );
        result.partialRefund = true;
        return;
      }

      tx.set(
        txRef,
        {
          orderId: resolvedOrderId,
          ...(emailLower ? { email: emailLower } : {}),
          status: 'REFUNDED',
          refundId: refundId || null,
          ...(incomingRefundAmt != null ? { refundAmount: totalRefundedAmt } : {}),
          refundedAt: nowIso,
          updatedAt: nowIso,
          expiresAt: nowIso,
        },
        { merge: true }
      );
    }

    if (!entRef || isPartialRefund) {
      return;
    }

    const txDurationDays =
      Number(prevTx.durationDays) ||
      (prevEnt.lastOrderId === resolvedOrderId ? Number(prevEnt.durationDays) || 0 : 0);
    const prevExp = prevEnt.expiresAt ? new Date(prevEnt.expiresAt) : null;
    const prevExpValid = prevExp && !Number.isNaN(prevExp.getTime());

    let nextExpiresIso = nowIso;
    let nextStatus = 'refunded';

    if (prevExpValid && prevExp > now && txDurationDays > 0) {
      const reducedMs = prevExp.getTime() - txDurationDays * 24 * 60 * 60 * 1000;
      if (reducedMs > now.getTime() + 60 * 1000) {
        // User still has stacked time remaining from earlier paid order(s)
        nextExpiresIso = new Date(reducedMs).toISOString();
        nextStatus = 'active';
      }
    }

    const entUpdate = {
      email: emailLower,
      status: nextStatus,
      expiresAt: nextExpiresIso,
      updatedAt: nowIso,
    };
    if (nextStatus === 'refunded') {
      entUpdate.refundId = refundId || null;
      entUpdate.refundedAt = nowIso;
    }

    tx.set(entRef, entUpdate, { merge: true });
    result.revoked = nextStatus === 'refunded';
    result.expiresAt = nextExpiresIso;
  });

  return result;
}

async function completeAdminMarkRefunded({
  orderId,
  email,
  refundId,
  refundAmount,
  adminMessage,
  customerName,
}, dbOverride = null) {
  const db = dbOverride || getDb();
  const cleanOrderId = String(orderId || '').trim();
  if (!cleanOrderId) {
    throw new Error('Missing orderId');
  }

  const revoked = await revokeProEntitlement(
    {
      email,
      orderId: cleanOrderId,
      refundId: refundId || `admin_ref_${cleanOrderId}`,
      refundAmount,
    },
    db
  );

  const cleanDocId = sanitizeDocId(cleanOrderId);
  const reqRef = db.collection('refund_requests').doc(cleanDocId);
  const txRef = db.collection('payment_transactions').doc(cleanDocId);
  const [reqSnap, txSnap] = await Promise.all([
    reqRef.get().catch(() => null),
    txRef.get().catch(() => null),
  ]);
  const existingReq = reqSnap && reqSnap.exists ? reqSnap.data() || {} : {};
  const existingTx = txSnap && txSnap.exists ? txSnap.data() || {} : {};
  const resolvedName =
    String(
      customerName || existingTx.customerName || existingReq.customerName || ''
    ).trim() || 'there';

  const defaultMsg = formatPersonalizedMessage(
    'Hi {name}, your refund has been sent! Please check your bank account and UPI app — the amount will reflect shortly.',
    resolvedName
  );
  const msg = bodyMessageOrDefault(adminMessage, defaultMsg, resolvedName);
  const nowIso = new Date().toISOString();
  await reqRef.set(
    {
      orderId: cleanOrderId,
      ...(revoked.email ? { email: revoked.email } : {}),
      ...(existingTx.plan && !existingReq.plan ? { plan: existingTx.plan } : {}),
      ...(existingTx.productTitle && !existingReq.productTitle
        ? { productTitle: existingTx.productTitle }
        : {}),
      ...(existingTx.amountInr && !existingReq.amountInr
        ? { amountInr: existingTx.amountInr }
        : {}),
      ...(!existingReq.reason
        ? { reason: 'Admin processed refund' }
        : {}),
      ...(!existingReq.requestedAt ? { requestedAt: nowIso } : {}),
      status: 'refunded',
      adminMessage: msg,
      refundedAt: nowIso,
      updatedAt: nowIso,
    },
    { merge: true }
  );

  return revoked;
}

function bodyMessageOrDefault(rawMsg, defaultMsg, customerName) {
  const trimmed = String(rawMsg || '').trim();
  if (!trimmed) return defaultMsg;
  return formatPersonalizedMessage(trimmed, customerName);
}

module.exports = {
  admin,
  getDb,
  PLANS,
  DEFAULT_PRICING_CONFIG,
  CF_API_VERSION,
  FAILED_ORDER_STATES,
  ACTIVE_REFUND_STATES,
  isValidTierId,
  resolvePlanMeta,
  normalizePricingConfig,
  getEffectivePricingConfig,
  formatPersonalizedMessage,
  sanitizeDocId,
  timingSafeStringEqual,
  getAdminEmails,
  getAppBaseUrl,
  getCashfreeConfig,
  readRawBody,
  verifyCashfreeWebhookSignature,
  verifyAdminCaller,
  verifyOptionalUserToken,
  fetchCashfreeOrderRefunds,
  fetchCashfreeLinkOrdersAndRefunds,
  recordOrderAttempt,
  grantProEntitlement,
  revokeProEntitlement,
  completeAdminMarkRefunded,
};
