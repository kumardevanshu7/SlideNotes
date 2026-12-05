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

async function grantProEntitlement({
  email,
  plan,
  durationDays,
  amountInr,
  orderId,
  productTitle,
  source = 'cashfree',
}) {
  const emailLower = String(email || '').trim().toLowerCase();
  if (!emailLower || !emailLower.includes('@') || emailLower.length > 254) {
    throw new Error('Invalid buyer email');
  }

  const db = getDb();
  const docRef = db.collection('pro_entitlements').doc(emailLower);
  const now = new Date();
  let finalExpiryIso = null;

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(docRef);
    let baseDate = now;
    if (snap.exists) {
      const prev = snap.data() || {};
      if (orderId && prev.lastOrderId === orderId) {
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
        grantedAt: now.toISOString(),
        expiresAt: finalExpiryIso,
        updatedAt: now.toISOString(),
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

module.exports = {
  getDb,
  resolvePlanMeta,
  grantProEntitlement,
};
