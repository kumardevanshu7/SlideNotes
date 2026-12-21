const {
  getDb,
  verifyOptionalUserToken,
  grantProEntitlement,
} = require('./_firebase_admin');

function normalizeGiftTicketResponse(data, docId) {
  if (!data || typeof data !== 'object') return null;
  return {
    email: String(data.email || docId || '').trim().toLowerCase(),
    status: String(data.status || 'pending').trim().toLowerCase(),
    plan: String(data.plan || 'monthly_30d'),
    planTitle: String(data.planTitle || 'Slide Notes Pro Gift'),
    durationDays: Number(data.durationDays) || 30,
    note: String(data.note || '').trim(),
    orderId: String(data.orderId || '').trim(),
    activatedAt: data.activatedAt || null,
    claimedAt: data.claimedAt || null,
    deactivatedAt: data.deactivatedAt || null,
    updatedAt: data.updatedAt || null,
  };
}

module.exports = async function handler(req, res) {
  if (req.method !== 'GET' && req.method !== 'POST') {
    res.setHeader('Allow', 'GET, POST');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  let decoded;
  try {
    decoded = await verifyOptionalUserToken(req);
    if (!decoded) {
      return res
        .status(401)
        .json({ ok: false, error: 'Missing Firebase Authorization token' });
    }
  } catch (err) {
    return res
      .status(err.statusCode || 401)
      .json({ ok: false, error: err.message || 'Unauthorized' });
  }

  const emailLower = String(decoded.email || '').trim().toLowerCase();
  if (!emailLower || !emailLower.includes('@')) {
    return res.status(400).json({ ok: false, error: 'Invalid account email' });
  }

  const db = getDb();
  const ticketRef = db.collection('pro_gift_tickets').doc(emailLower);

  try {
    if (req.method === 'GET') {
      const snap = await ticketRef.get();
      if (!snap.exists) {
        return res.status(200).json({ ok: true, ticket: null });
      }
      const ticket = normalizeGiftTicketResponse(snap.data() || {}, snap.id);
      // Only expose pending tickets to the client app as claimable
      if (!ticket || ticket.status !== 'pending') {
        return res.status(200).json({ ok: true, ticket: null, status: ticket ? ticket.status : 'none' });
      }
      return res.status(200).json({ ok: true, ticket });
    }

    // POST -> claim pending Pro gift ticket securely server-side
    const snap = await ticketRef.get();
    if (!snap.exists) {
      return res.status(404).json({
        ok: false,
        error: 'No Pro gift ticket found for this account.',
      });
    }

    const raw = snap.data() || {};
    const status = String(raw.status || '').trim().toLowerCase();
    if (status === 'deactivated') {
      return res.status(409).json({
        ok: false,
        deactivated: true,
        error: 'This Pro gift ticket has been deactivated.',
      });
    }
    if (status === 'claimed') {
      return res.status(200).json({
        ok: true,
        alreadyClaimed: true,
        ticket: normalizeGiftTicketResponse(raw, snap.id),
      });
    }
    if (status !== 'pending') {
      return res.status(409).json({
        ok: false,
        error: 'This Pro gift ticket is not available to claim.',
      });
    }

    const durationDays = Math.min(Math.max(Number(raw.durationDays) || 30, 1), 3650);
    const plan = String(raw.plan || 'monthly_30d');
    const planTitle = String(raw.planTitle || `${durationDays}-Day Pro Gift`);
    const orderId = String(raw.orderId || `gift_${emailLower}_${Date.now()}`);

    const grantOutcome = await grantProEntitlement(
      {
        email: emailLower,
        plan,
        productTitle: planTitle,
        durationDays,
        amountInr: 0,
        orderId,
        source: 'admin_gift',
        paymentMethod: 'Admin Gift',
      },
      db
    );

    const nowIso = new Date().toISOString();
    const updatedTicket = {
      ...raw,
      email: emailLower,
      status: 'claimed',
      claimedAt: nowIso,
      claimedByUid: decoded.uid || null,
      expiresAt: grantOutcome.expiresAt || null,
      updatedAt: nowIso,
    };
    await ticketRef.set(updatedTicket, { merge: true });

    return res.status(200).json({
      ok: true,
      claimed: true,
      expiresAt: grantOutcome.expiresAt || null,
      ticket: normalizeGiftTicketResponse(updatedTicket, snap.id),
    });
  } catch (err) {
    console.error('Claim pro gift error:', err);
    return res.status(500).json({
      ok: false,
      error: 'Failed to process Pro gift ticket',
    });
  }
};
