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

function resolvePlanMeta({ tierId, amountInr = 0, hint = '' }) {
  const key = `${tierId || ''} ${hint || ''}`.toLowerCase();
  if (key.includes('annual') || key.includes('year') || amountInr >= 250) {
    return { plan: 'annual', durationDays: 365, amountInr: 269, title: 'Annual Pro (1 Year)' };
  }
  if (key.includes('quarter') || key.includes('3 month') || amountInr >= 150) {
    return { plan: 'quarterly', durationDays: 90, amountInr: 199, title: 'Quarterly Pro (3 Months)' };
  }
  return { plan: 'monthly_30d', durationDays: 30, amountInr: 9, title: '30-Day Pro Pass' };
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
  failureReason = null,
  checkoutUrl = null,
}) {
  if (!orderId) return null;
  const db = getDb();
  const cleanTxId = String(orderId).replace(/[^a-zA-Z0-9_-]/g, '_');
  const nowIso = new Date().toISOString();
  const txRef = db.collection('payment_transactions').doc(cleanTxId);
  const existing = await txRef.get();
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
  const payload = {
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
    ...(failureReason ? { failureReason: String(failureReason).slice(0, 200) } : {}),
    ...(checkoutUrl && !prev.checkoutUrl ? { checkoutUrl } : {}),
    createdAt: prev.createdAt || prev.paidAt || nowIso,
    updatedAt: nowIso,
  };

  await txRef.set(payload, { merge: true });
  return payload;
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
}) {
  const emailLower = String(email || '').trim().toLowerCase();
  if (!emailLower || !emailLower.includes('@') || emailLower.length > 254) {
    throw new Error('Invalid buyer email');
  }

  const db = getDb();
  const docRef = db.collection('pro_entitlements').doc(emailLower);
  const now = new Date();
  const txDocId = String(orderId || `tx_${now.getTime()}`).replace(/[^a-zA-Z0-9_-]/g, '_');
  const txRef = db.collection('payment_transactions').doc(txDocId);
  let finalExpiryIso = null;

  await db.runTransaction(async (tx) => {
    // ALL Firestore transaction reads MUST come before any writes!
    const [snap, prevTxSnap] = await Promise.all([
      tx.get(docRef),
      tx.get(txRef),
    ]);
    const prev = snap.exists ? snap.data() || {} : {};
    const prevTx = prevTxSnap.exists ? prevTxSnap.data() || {} : {};

    let baseDate = now;
    if (snap.exists) {
      if (orderId && prev.lastOrderId === orderId && prevTx.status === 'PAID') {
        finalExpiryIso = prev.expiresAt || null;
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
    finalExpiryIso = expiresAt.toISOString();
    const nowIso = now.toISOString();

    tx.set(
      docRef,
      {
        email: emailLower,
        plan,
        status: 'active',
        amountInr,
        durationDays,
        lastOrderId: orderId || null,
        productTitle: productTitle || `Slide Notes Pro (${plan})`,
        source,
        grantedAt: nowIso,
        expiresAt: finalExpiryIso,
        updatedAt: nowIso,
      },
      { merge: true }
    );

    tx.set(
      txRef,
      {
        orderId: orderId || txDocId,
        email: emailLower,
        plan,
        productTitle: productTitle || `Slide Notes Pro (${plan})`,
        amountInr,
        durationDays,
        source,
        status: 'PAID',
        ...(paymentMethod ? { paymentMethod } : {}),
        ...(cfPaymentId ? { cfPaymentId } : {}),
        createdAt: prevTx.createdAt || nowIso,
        paidAt: prevTx.paidAt || nowIso,
        updatedAt: nowIso,
        expiresAt: finalExpiryIso,
      },
      { merge: true }
    );
  });

  return {
    email: emailLower,
    plan,
    durationDays,
    expiresAt: finalExpiryIso,
  };
}

async function revokeProEntitlement({
  email,
  orderId,
  refundId,
  refundAmount,
}) {
  const db = getDb();
  const nowIso = new Date().toISOString();
  let emailLower = String(email || '').trim().toLowerCase();

  // Look up email from transaction or entitlement doc if webhook omitted customer email
  if (!emailLower && orderId) {
    const cleanTxId = String(orderId).replace(/[^a-zA-Z0-9_-]/g, '_');
    const txSnap = await db.collection('payment_transactions').doc(cleanTxId).get();
    if (txSnap.exists && txSnap.data()?.email) {
      emailLower = String(txSnap.data().email).trim().toLowerCase();
    } else {
      const entMatches = await db
        .collection('pro_entitlements')
        .where('lastOrderId', '==', orderId)
        .limit(1)
        .get();
      if (!entMatches.empty) {
        emailLower = entMatches.docs[0].id;
      }
    }
  }

  if (orderId) {
    const cleanTxId = String(orderId).replace(/[^a-zA-Z0-9_-]/g, '_');
    await db
      .collection('payment_transactions')
      .doc(cleanTxId)
      .set(
        {
          orderId,
          ...(emailLower ? { email: emailLower } : {}),
          status: 'REFUNDED',
          refundId: refundId || null,
          ...(refundAmount != null ? { refundAmount } : {}),
          refundedAt: nowIso,
          updatedAt: nowIso,
          expiresAt: nowIso,
        },
        { merge: true }
      );
  }

  if (!emailLower) {
    return { revoked: false, orderId: orderId || null };
  }

  await db.runTransaction(async (tx) => {
    const docRef = db.collection('pro_entitlements').doc(emailLower);
    const snap = await tx.get(docRef);
    const prev = snap.exists ? snap.data() || {} : {};
    // Revoke if orderId matches or no orderId filter was supplied
    if (!orderId || !prev.lastOrderId || prev.lastOrderId === orderId) {
      tx.set(
        docRef,
        {
          email: emailLower,
          status: 'refunded',
          refundId: refundId || null,
          refundedAt: nowIso,
          expiresAt: nowIso,
          updatedAt: nowIso,
        },
        { merge: true }
      );
    }
  });

  return {
    revoked: true,
    email: emailLower,
    orderId: orderId || null,
  };
}

module.exports = {
  admin,
  getDb,
  resolvePlanMeta,
  recordOrderAttempt,
  grantProEntitlement,
  revokeProEntitlement,
};
