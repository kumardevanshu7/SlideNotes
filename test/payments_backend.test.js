const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const EventEmitter = require('node:events');
const Module = require('node:module');

// Set required env vars before loading handlers
process.env.FIREBASE_SERVICE_ACCOUNT_JSON = JSON.stringify({
  type: 'service_account',
  project_id: 'test-project',
  private_key_id: 'key1',
  private_key: '-----BEGIN PRIVATE KEY-----\nMIIBVwIBADANBgkqhkiG9w0BAQEFAASCAT8wggE7AgEAAkEA\n-----END PRIVATE KEY-----\n',
  client_email: 'test@test-project.iam.gserviceaccount.com',
});
process.env.CASHFREE_APP_ID = 'cf_test_app';
process.env.CASHFREE_SECRET_KEY = 'cf_test_secret';
process.env.CASHFREE_ENV = 'sandbox';
process.env.WEBHOOK_SECRET = 'sp_test_secret_123';
process.env.APP_BASE_URL = 'https://slidenotes.vercel.app';

class DeleteTransform {}
const FieldValue = {
  delete: () => new DeleteTransform(),
};

let mockDb;
let mockVerifyIdToken = async (token) => {
  if (token === 'admin-token') {
    return {
      uid: 'admin-uid',
      email: 'kumardevanshu3001@gmail.com',
      email_verified: true,
    };
  }
  if (token === 'unverified-admin') {
    return {
      uid: 'admin-uid',
      email: 'kumardevanshu3001@gmail.com',
      email_verified: false,
    };
  }
  if (token === 'gift-user-token') {
    return {
      uid: 'gift-uid-1',
      email: 'friend@example.com',
      email_verified: true,
    };
  }
  throw new Error('Invalid token');
};

const firebaseAdminStub = {
  initializeApp: () => ({}),
  apps: [{}],
  credential: { cert: (x) => x },
  firestore: Object.assign(() => mockDb, { FieldValue }),
  auth: () => ({
    verifyIdToken: (t) => mockVerifyIdToken(t),
  }),
};

const origLoad = Module._load;
Module._load = function (request, parent, isMain) {
  if (request === 'firebase-admin') {
    return firebaseAdminStub;
  }
  if (request === 'firebase-admin/firestore') {
    return { FieldValue };
  }
  return origLoad.apply(this, arguments);
};

// In-memory Firestore mock supporting collections, docs, queries, and runTransaction
function createMockDb() {
  const collections = new Map();

  function getColMap(name) {
    if (!collections.has(name)) collections.set(name, new Map());
    return collections.get(name);
  }

  function applyFieldOps(target, patch) {
    const out = { ...target };
    for (const [k, v] of Object.entries(patch)) {
      if (v && v.constructor && v.constructor.name === 'DeleteTransform') {
        delete out[k];
      } else if (v === FieldValue.delete()) {
        delete out[k];
      } else {
        out[k] = v;
      }
    }
    return out;
  }

  function makeDocRef(colName, docId) {
    const ref = {
      id: docId,
      path: `${colName}/${docId}`,
      async get() {
        const col = getColMap(colName);
        const exists = col.has(docId);
        const data = exists ? structuredClone(col.get(docId)) : undefined;
        return {
          id: docId,
          ref,
          exists,
          data: () => (exists ? structuredClone(data) : undefined),
        };
      },
      async set(payload, opts = {}) {
        const col = getColMap(colName);
        const prev = opts.merge && col.has(docId) ? col.get(docId) : {};
        col.set(docId, applyFieldOps(prev, payload));
      },
      async delete() {
        const col = getColMap(colName);
        col.delete(docId);
      },
    };
    return ref;
  }

  function makeQuery(colName, filters = [], maxLimit = Infinity) {
    return {
      where(field, op, val) {
        return makeQuery(colName, [...filters, { field, op, val }], maxLimit);
      },
      limit(n) {
        return makeQuery(colName, filters, n);
      },
      async get() {
        const col = getColMap(colName);
        const docs = [];
        for (const [id, data] of col.entries()) {
          let match = true;
          for (const f of filters) {
            if (f.op === '==' && data[f.field] !== f.val) {
              match = false;
              break;
            }
          }
          if (match) {
            const ref = makeDocRef(colName, id);
            docs.push({
              id,
              ref,
              exists: true,
              data: () => structuredClone(data),
            });
          }
          if (docs.length >= maxLimit) break;
        }
        return {
          empty: docs.length === 0,
          docs,
        };
      },
    };
  }

  return {
    _collections: collections,
    collection(name) {
      return {
        doc: (id) => makeDocRef(name, id),
        where: (field, op, val) => makeQuery(name, [{ field, op, val }], Infinity),
        limit: (n) => makeQuery(name, [], n),
        get: () => makeQuery(name, [], Infinity).get(),
      };
    },
    async runTransaction(fn) {
      const writes = [];
      const tx = {
        get: (docRef) => docRef.get(),
        set: (docRef, payload, opts) => {
          writes.push({ docRef, payload, opts });
        },
      };
      const res = await fn(tx);
      for (const w of writes) {
        await w.docRef.set(w.payload, w.opts);
      }
      return res;
    },
  };
}

mockDb = createMockDb();

const fbHelper = require('../api/_firebase_admin');
const checkoutHandler = require('../api/cashfree-checkout');
const webhookHandler = require('../api/cashfree-webhook');
const verifyHandler = require('../api/cashfree-verify');
const createOrderHandler = require('../api/cashfree-create-order');
const superprofileHandler = require('../api/superprofile-webhook');
const adminHandler = require('../api/admin-payments');
const pricingHandler = require('../api/pricing');
const claimGiftHandler = require('../api/claim-pro-gift');

function createRes() {
  const res = {
    statusCode: 200,
    headers: {},
    body: undefined,
    rawBody: '',
    setHeader(k, v) {
      this.headers[k.toLowerCase()] = v;
    },
    writeHead(code, hdrs) {
      this.statusCode = code;
      Object.assign(this.headers, hdrs || {});
    },
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(data) {
      this.body = data;
      return this;
    },
    send(text) {
      this.rawBody = text;
      return this;
    },
    end() {
      return this;
    },
  };
  return res;
}

function createRawReq({ method = 'POST', headers = {}, rawBody = '', query = {}, body } = {}) {
  const emitter = new EventEmitter();
  emitter.method = method;
  emitter.headers = headers;
  emitter.query = query;
  if (body !== undefined) {
    emitter.body = body;
  } else {
    emitter.rawBody = rawBody;
  }
  emitter.socket = { remoteAddress: '127.0.0.1' };
  return emitter;
}

function signCashfree(rawBody, timestamp, secret = 'cf_test_secret') {
  return crypto
    .createHmac('sha256', secret)
    .update(`${timestamp}${rawBody}`)
    .digest('base64');
}

test.beforeEach(() => {
  mockDb = createMockDb();
  process.env.WEBHOOK_SECRET = 'sp_test_secret_123';
});

test('A1: cashfree-checkout blocks reflected XSS in sessionId and sets CSP/nosniff', async () => {
  const req = createRawReq({
    method: 'GET',
    query: { sessionId: '</script><script>alert(1)</script>' },
  });
  const res = createRes();
  await checkoutHandler(req, res);
  assert.equal(res.statusCode, 400);
  assert.equal(res.headers['x-content-type-options'], 'nosniff');
  assert.match(res.headers['content-security-policy'], /script-src 'nonce-/);
  assert.doesNotMatch(res.rawBody, /alert\(1\)/);
});

test('A1 + A12: cashfree-checkout valid session escapes safely and returned=1 starts neutral', async () => {
  const req1 = createRawReq({
    method: 'GET',
    query: { sessionId: 'session_valid_1234567890' },
  });
  const res1 = createRes();
  await checkoutHandler(req1, res1);
  assert.equal(res1.statusCode, 200);
  assert.match(res1.rawBody, /"session_valid_1234567890"/);
  assert.match(res1.headers['content-security-policy'], /form-action 'self' https:\/\/\*\.cashfree\.com/);

  const req2 = createRawReq({
    method: 'GET',
    query: { returned: '1', order_id: 'sn_test_1' },
  });
  const res2 = createRes();
  await checkoutHandler(req2, res2);
  assert.equal(res2.statusCode, 200);
  assert.match(res2.rawBody, /Checking your payment\.\.\./);
  assert.doesNotMatch(res2.rawBody, /Payment Complete — Slide Notes/);
});

test('A2: grantProEntitlement refuses to re-grant a REFUNDED transaction', async () => {
  await fbHelper.grantProEntitlement({
    email: 'user@example.com',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'sn_ref_1',
  });
  await fbHelper.revokeProEntitlement({
    email: 'user@example.com',
    orderId: 'sn_ref_1',
    refundId: 'ref_1',
    refundAmount: 9,
  });

  const regrant = await fbHelper.grantProEntitlement({
    email: 'user@example.com',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'sn_ref_1',
  });
  assert.equal(regrant.refunded, true);

  const txDoc = await mockDb.collection('payment_transactions').doc('sn_ref_1').get();
  const entDoc = await mockDb.collection('pro_entitlements').doc('user@example.com').get();
  assert.equal(txDoc.data().status, 'REFUNDED');
  assert.equal(entDoc.data().status, 'refunded');
});

test('A2: snl_ Payment Link verification checks refunds and fails closed on Cashfree error', async () => {
  const origFetch = global.fetch;
  try {
    // 1) Refunded snl_ link -> returns refunded: true, status REFUNDED
    global.fetch = async (url) => {
      if (url.endsWith('/links/snl_123')) {
        return {
          ok: true,
          status: 200,
          json: async () => ({
            link_id: 'snl_123',
            link_status: 'PAID',
            link_amount: 199,
            link_notes: { plan: 'quarterly', email: 'buyer@example.com' },
          }),
        };
      }
      if (url.endsWith('/links/snl_123/orders')) {
        return {
          ok: true,
          status: 200,
          json: async () => [{ order_id: 'cf_ord_999', order_status: 'PAID' }],
        };
      }
      if (url.endsWith('/orders/cf_ord_999/payments')) {
        return {
          ok: true,
          status: 200,
          json: async () => [{ payment_status: 'SUCCESS', payment_group: 'UPI', cf_payment_id: 'pay_1' }],
        };
      }
      if (url.endsWith('/orders/cf_ord_999/refunds')) {
        return {
          ok: true,
          status: 200,
          json: async () => [{ refund_id: 'cf_ref_1', refund_status: 'SUCCESS', refund_amount: 199 }],
        };
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const res = createRes();
    await verifyHandler(
      createRawReq({ rawBody: JSON.stringify({ orderId: 'snl_123' }) }),
      res
    );
    assert.equal(res.statusCode, 200);
    assert.equal(res.body.paid, false);
    assert.equal(res.body.refunded, true);
    assert.equal(res.body.orderStatus, 'REFUNDED');

    // 2) Refunds API throws -> fails closed (500), never grants Pro
    global.fetch = async (url) => {
      if (url.endsWith('/orders/sn_err_1')) {
        return {
          ok: true,
          status: 200,
          json: async () => ({
            order_id: 'sn_err_1',
            order_status: 'PAID',
            order_amount: 199,
            order_tags: { plan: 'quarterly', email: 'buyer2@example.com' },
          }),
        };
      }
      if (url.endsWith('/orders/sn_err_1/refunds')) {
        return { ok: false, status: 503, json: async () => ({}) };
      }
      throw new Error(`Unexpected URL: ${url}`);
    };
    const resErr = createRes();
    await verifyHandler(
      createRawReq({ rawBody: JSON.stringify({ orderId: 'sn_err_1' }) }),
      resErr
    );
    assert.equal(resErr.statusCode, 500);
    const entAfterErr = await mockDb.collection('pro_entitlements').doc('buyer2@example.com').get();
    assert.equal(entAfterErr.exists, false);
  } finally {
    global.fetch = origFetch;
  }
});

test('A3: Buying order A then order B and re-verifying A does not double-credit', async () => {
  const g1 = await fbHelper.grantProEntitlement({
    email: 'stack@example.com',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'order_A',
  });
  const g2 = await fbHelper.grantProEntitlement({
    email: 'stack@example.com',
    plan: 'quarterly',
    durationDays: 90,
    amountInr: 199,
    orderId: 'order_B',
  });
  const g1Again = await fbHelper.grantProEntitlement({
    email: 'stack@example.com',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'order_A',
  });

  assert.equal(g1Again.alreadyGranted, true);
  assert.equal(g1Again.expiresAt, g2.expiresAt);
  assert.notEqual(g1.expiresAt, g2.expiresAt);
});

test('A4: Cashfree webhook & verify reject unsigned/stale webhooks and accept raw-byte HMAC', async () => {
  const payloadObj = {
    type: 'REFUND_STATUS_WEBHOOK',
    data: { refund: { order_id: 'sn_1', refund_status: 'SUCCESS', refund_id: 'r1', refund_amount: 9 } },
  };
  const unsignedRaw = JSON.stringify(payloadObj);

  // Unsigned to /api/cashfree-webhook -> 401
  const res1 = createRes();
  await webhookHandler(createRawReq({ rawBody: unsignedRaw }), res1);
  assert.equal(res1.statusCode, 401);

  // Unsigned to /api/cashfree-verify -> 401
  const res2 = createRes();
  await verifyHandler(createRawReq({ rawBody: unsignedRaw }), res2);
  assert.equal(res2.statusCode, 401);

  // Stale timestamp (> 5 minutes old) -> 401
  const staleTs = String(Date.now() - 10 * 60 * 1000);
  const res3 = createRes();
  await webhookHandler(
    createRawReq({
      rawBody: unsignedRaw,
      headers: {
        'x-webhook-timestamp': staleTs,
        'x-webhook-signature': signCashfree(unsignedRaw, staleTs),
      },
    }),
    res3
  );
  assert.equal(res3.statusCode, 401);

  // Valid raw body with non-canonical whitespace + re-fetch confirmation -> 200
  await fbHelper.grantProEntitlement({
    email: 'victim@example.com',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'sn_1',
  });
  const nonCanonicalRaw = '{\n  "type": "REFUND_STATUS_WEBHOOK",\n  "data": { "refund": { "order_id": "sn_1", "refund_status": "SUCCESS", "refund_id": "r1", "refund_amount": 9 } }\n}';
  const freshTs = String(Date.now());
  const origFetch = global.fetch;
  try {
    global.fetch = async (url) => {
      assert.match(url, /\/orders\/sn_1\/refunds$/);
      return {
        ok: true,
        status: 200,
        json: async () => [{ refund_id: 'r1', refund_status: 'SUCCESS', refund_amount: 9 }],
      };
    };
    const res4 = createRes();
    await webhookHandler(
      createRawReq({
        rawBody: nonCanonicalRaw,
        headers: {
          'x-webhook-timestamp': freshTs,
          'x-webhook-signature': signCashfree(nonCanonicalRaw, freshTs),
        },
      }),
      res4
    );
    assert.equal(res4.statusCode, 200);
    assert.equal(res4.body.refunded, true);
    const ent = await mockDb.collection('pro_entitlements').doc('victim@example.com').get();
    assert.equal(ent.data().status, 'refunded');
  } finally {
    global.fetch = origFetch;
  }
});

test('A5 + A6: SuperProfile webhook fails closed, requires secret & status whitelist, writes ledger, and handles refunds', async () => {
  // Missing WEBHOOK_SECRET -> 500
  delete process.env.WEBHOOK_SECRET;
  const rNoEnv = createRes();
  await superprofileHandler(
    createRawReq({ body: { email: 'a@b.com', order_id: 'sp_1', status: 'paid' } }),
    rNoEnv
  );
  assert.equal(rNoEnv.statusCode, 500);

  // Restore secret; wrong secret -> 401
  process.env.WEBHOOK_SECRET = 'sp_test_secret_123';
  const rBadSec = createRes();
  await superprofileHandler(
    createRawReq({
      headers: { 'x-webhook-secret': 'wrong' },
      body: { email: 'a@b.com', order_id: 'sp_1', status: 'paid' },
    }),
    rBadSec
  );
  assert.equal(rBadSec.statusCode, 401);

  // Pending / empty status -> ignored, no entitlement granted
  for (const st of ['', 'pending', 'initiated', 'failed']) {
    const rIgn = createRes();
    await superprofileHandler(
      createRawReq({
        headers: { 'x-webhook-secret': 'sp_test_secret_123' },
        body: { email: 'a@b.com', order_id: 'sp_1', status: st },
      }),
      rIgn
    );
    assert.equal(rIgn.statusCode, 200);
    assert.equal(rIgn.body.ignored, true);
  }
  assert.equal((await mockDb.collection('pro_entitlements').doc('a@b.com').get()).exists, false);

  // Valid paid -> grants & writes payment_transactions; second order + replay first order -> idempotent
  const rPaid1 = createRes();
  await superprofileHandler(
    createRawReq({
      headers: { 'x-webhook-secret': 'sp_test_secret_123' },
      body: { email: 'a@b.com', order_id: 'sp_1', status: 'paid', amount: 9 },
    }),
    rPaid1
  );
  assert.equal(rPaid1.statusCode, 200);
  assert.equal((await mockDb.collection('payment_transactions').doc('sp_1').get()).data().status, 'PAID');

  const rPaid2 = createRes();
  await superprofileHandler(
    createRawReq({
      headers: { 'x-webhook-secret': 'sp_test_secret_123' },
      body: { email: 'a@b.com', order_id: 'sp_2', status: 'completed', amount: 199 },
    }),
    rPaid2
  );
  const expAfter2 = (await mockDb.collection('pro_entitlements').doc('a@b.com').get()).data().expiresAt;

  const rReplay1 = createRes();
  await superprofileHandler(
    createRawReq({
      headers: { 'x-webhook-secret': 'sp_test_secret_123' },
      body: { email: 'a@b.com', order_id: 'sp_1', status: 'paid', amount: 9 },
    }),
    rReplay1
  );
  assert.equal(rReplay1.body.alreadyGranted, true);
  assert.equal((await mockDb.collection('pro_entitlements').doc('a@b.com').get()).data().expiresAt, expAfter2);

  // Refund event -> subtracts sp_2 (90d), leaving sp_1 (~30d) active
  const rRef = createRes();
  await superprofileHandler(
    createRawReq({
      headers: { 'x-webhook-secret': 'sp_test_secret_123' },
      body: { email: 'a@b.com', order_id: 'sp_2', status: 'refunded', refund_amount: 199 },
    }),
    rRef
  );
  assert.equal(rRef.statusCode, 200);
  assert.equal(rRef.body.refunded, true);
  assert.equal((await mockDb.collection('payment_transactions').doc('sp_2').get()).data().status, 'REFUNDED');
  const entAfterRef = (await mockDb.collection('pro_entitlements').doc('a@b.com').get()).data();
  assert.equal(entAfterRef.status, 'active');
  const remainingDays = (Date.parse(entAfterRef.expiresAt) - Date.now()) / 86400000;
  assert.ok(remainingDays > 28 && remainingDays < 31);
});

test('A7: Partial refund does not wipe active Pro entitlement', async () => {
  await fbHelper.grantProEntitlement({
    email: 'partial@example.com',
    plan: 'quarterly',
    durationDays: 90,
    amountInr: 199,
    orderId: 'sn_part_1',
  });
  const res = await fbHelper.revokeProEntitlement({
    email: 'partial@example.com',
    orderId: 'sn_part_1',
    refundId: 'ref_part_1',
    refundAmount: 50,
  });
  assert.equal(res.partialRefund, true);
  assert.equal(res.revoked, false);
  const ent = (await mockDb.collection('pro_entitlements').doc('partial@example.com').get()).data();
  const tx = (await mockDb.collection('payment_transactions').doc('sn_part_1').get()).data();
  assert.equal(ent.status, 'active');
  assert.equal(tx.status, 'PAID');
  assert.equal(tx.refundAmount, 50);
});

test('A9: Admin trigger_cashfree_refund enforces lock, amount cap, and idempotent refundId', async () => {
  await fbHelper.grantProEntitlement({
    email: 'realbuyer@example.com',
    plan: 'quarterly',
    durationDays: 90,
    amountInr: 199,
    orderId: 'sn_adm_1',
  });

  // Unverified email claim rejected (A13)
  const rUnverified = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer unverified-admin' },
      body: { action: 'trigger_cashfree_refund', orderId: 'sn_adm_1', amountInr: 199 },
    }),
    rUnverified
  );
  assert.equal(rUnverified.statusCode, 403);

  // Amount > tx amount -> 400
  const rTooMuch = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: { action: 'trigger_cashfree_refund', orderId: 'sn_adm_1', amountInr: 500 },
    }),
    rTooMuch
  );
  assert.equal(rTooMuch.statusCode, 400);

  // Valid refund -> calls Cashfree once with deterministic refund_id and uses tx.email (not spoofed body.email)
  let cashfreeCalls = 0;
  let capturedRefundId = null;
  const origFetch = global.fetch;
  try {
    global.fetch = async (_url, opts) => {
      cashfreeCalls++;
      const sent = JSON.parse(opts.body);
      capturedRefundId = sent.refund_id;
      return {
        ok: true,
        status: 200,
        json: async () => ({ refund_id: sent.refund_id }),
      };
    };

    const rOk = createRes();
    await adminHandler(
      createRawReq({
        method: 'POST',
        headers: { authorization: 'Bearer admin-token' },
        body: {
          action: 'trigger_cashfree_refund',
          orderId: 'sn_adm_1',
          email: 'wrong-spoofed@example.com',
          amountInr: 199,
        },
      }),
      rOk
    );
    assert.equal(rOk.statusCode, 200);
    assert.equal(cashfreeCalls, 1);
    assert.equal(capturedRefundId, 'snref_sn_adm_1_1');
    assert.equal((await mockDb.collection('pro_entitlements').doc('realbuyer@example.com').get()).data().status, 'refunded');

    // Second click -> 409 conflict, Cashfree NOT called again
    const rDup = createRes();
    await adminHandler(
      createRawReq({
        method: 'POST',
        headers: { authorization: 'Bearer admin-token' },
        body: { action: 'trigger_cashfree_refund', orderId: 'sn_adm_1', amountInr: 199 },
      }),
      rDup
    );
    assert.equal(rDup.statusCode, 409);
    assert.equal(cashfreeCalls, 1);
  } finally {
    global.fetch = origFetch;
  }
});

test('A10: recordOrderAttempt never downgrades PAID or REFUNDED transactions', async () => {
  await fbHelper.grantProEntitlement({
    email: 'race@example.com',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'sn_race_1',
  });
  await fbHelper.recordOrderAttempt({
    orderId: 'sn_race_1',
    email: 'race@example.com',
    status: 'FAILED',
    failureReason: 'Late webhook',
  });
  const tx = (await mockDb.collection('payment_transactions').doc('sn_race_1').get()).data();
  assert.equal(tx.status, 'PAID');
});

test('A11: cashfree-create-order rejects invalid tierId and ignores spoofed Host header', async () => {
  const rBadTier = createRes();
  await createOrderHandler(
    createRawReq({
      method: 'POST',
      headers: { host: 'evil-attacker.com' },
      body: { email: 'buyer@example.com', tierId: 'hack_free' },
    }),
    rBadTier
  );
  assert.equal(rBadTier.statusCode, 400);

  const origFetch = global.fetch;
  try {
    let sentNotifyUrl = null;
    global.fetch = async (_url, opts) => {
      const payload = JSON.parse(opts.body);
      sentNotifyUrl = payload.link_meta && payload.link_meta.notify_url;
      return {
        ok: true,
        status: 200,
        json: async () => ({
          link_id: payload.link_id,
          cf_link_id: 'cf_link_1',
          link_url: 'https://payments-test.cashfree.com/links/test123',
        }),
      };
    };

    const rOk = createRes();
    await createOrderHandler(
      createRawReq({
        method: 'POST',
        headers: { host: 'evil-attacker.com' },
        body: { email: 'buyer@example.com', tierId: 'quarterly' },
      }),
      rOk
    );
    assert.equal(rOk.statusCode, 200);
    assert.equal(sentNotifyUrl, 'https://slidenotes.vercel.app/api/cashfree-webhook');
    assert.ok(rOk.body.checkoutUrl.startsWith('https://slidenotes.vercel.app/api/cashfree-checkout'));
  } finally {
    global.fetch = origFetch;
  }
});

test('A8: admin-payments GET does not sync on ?sync=1, projects safe user fields, and POST sync_pending syncs PENDING', async () => {
  await mockDb.collection('users').doc('u1').set({
    email: 'u1@example.com',
    displayName: 'User One',
    username: 'u1',
    profession: 'Doctor',
    secretInternalFlag: 'should_not_leak',
    updatedAt: new Date().toISOString(),
  });
  await fbHelper.recordOrderAttempt({
    orderId: 'sn_pend_1',
    email: 'u1@example.com',
    plan: 'monthly_30d',
    amountInr: 9,
    durationDays: 30,
    status: 'PENDING',
  });

  let fetchCount = 0;
  const origFetch = global.fetch;
  try {
    global.fetch = async (url) => {
      fetchCount++;
      if (url.endsWith('/orders/sn_pend_1')) {
        return {
          ok: true,
          status: 200,
          json: async () => ({
            order_id: 'sn_pend_1',
            order_status: 'PAID',
            order_amount: 9,
            order_tags: { plan: 'monthly_30d', email: 'u1@example.com' },
          }),
        };
      }
      if (url.endsWith('/orders/sn_pend_1/refunds')) {
        return { ok: true, status: 200, json: async () => [] };
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    // GET ?sync=1 must NOT call Cashfree
    const rGet = createRes();
    await adminHandler(
      createRawReq({
        method: 'GET',
        query: { sync: '1' },
        headers: { authorization: 'Bearer admin-token' },
      }),
      rGet
    );
    assert.equal(rGet.statusCode, 200);
    assert.equal(fetchCount, 0);
    assert.equal(rGet.body.users[0].secretInternalFlag, undefined);
    assert.equal(rGet.body.users[0].proStatus, 'FREE');

    // POST sync_pending DOES sync PENDING order
    const rPost = createRes();
    await adminHandler(
      createRawReq({
        method: 'POST',
        headers: { authorization: 'Bearer admin-token' },
        body: { action: 'sync_pending' },
      }),
      rPost
    );
    assert.equal(rPost.statusCode, 200);
    assert.equal(fetchCount, 2);
    assert.equal(rPost.body.syncResults[0].status, 'PAID');
    assert.equal(rPost.body.users[0].proStatus, 'PRO_ACTIVE');
  } finally {
    global.fetch = origFetch;
  }
});

test('Dynamic pricing & offers: admin update_pricing drives GET /api/pricing and cashfree-create-order amount', async () => {
  const rUpdate = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: {
        action: 'update_pricing',
        pricing: {
          offerBannerEnabled: true,
          offerBannerText: 'Diwali Sale — 50% OFF',
          highlightPlanId: 'quarterly',
          plans: {
            monthly_30d: { amountInr: 19, originalAmountInr: 49, badgeText: 'Hot' },
            quarterly: { amountInr: 149, originalAmountInr: 299, badgeText: '' },
            annual: { amountInr: 249, originalAmountInr: 499, badgeText: 'Best Value' },
          },
        },
      },
    }),
    rUpdate
  );
  assert.equal(rUpdate.statusCode, 200);
  assert.equal(rUpdate.body.pricing.offerBannerEnabled, true);
  assert.equal(rUpdate.body.pricing.plans.quarterly.amountInr, 149);

  const rPublic = createRes();
  await pricingHandler(createRawReq({ method: 'GET' }), rPublic);
  assert.equal(rPublic.statusCode, 200);
  assert.equal(rPublic.body.offerBannerText, 'Diwali Sale — 50% OFF');
  assert.equal(rPublic.body.highlightPlanId, 'quarterly');
  assert.equal(rPublic.body.plans.quarterly.amountInr, 149);

  const origFetch = global.fetch;
  try {
    let chargedAmount = null;
    global.fetch = async (_url, opts) => {
      const payload = JSON.parse(opts.body);
      chargedAmount = payload.link_amount;
      return {
        ok: true,
        status: 200,
        json: async () => ({
          link_id: payload.link_id,
          cf_link_id: 'cf_dyn_1',
          link_url: 'https://payments-test.cashfree.com/links/dyn149',
        }),
      };
    };
    const rOrder = createRes();
    await createOrderHandler(
      createRawReq({
        method: 'POST',
        body: { email: 'buyer@example.com', tierId: 'quarterly' },
      }),
      rOrder
    );
    assert.equal(rOrder.statusCode, 200);
    assert.equal(chargedAmount, 149);
    assert.equal(rOrder.body.amountInr, 149);
  } finally {
    global.fetch = origFetch;
  }
});

test('Refund personalization, snl_ Cashfree link refund, reason preservation, and safe order delete', async () => {
  await fbHelper.grantProEntitlement({
    email: 'aryan@example.com',
    name: 'Aryan Sharma',
    plan: 'monthly_30d',
    durationDays: 30,
    amountInr: 9,
    orderId: 'snl_ref_1',
    cfOrderId: 'cf_order_for_snl_1',
  });
  await mockDb.collection('refund_requests').doc('snl_ref_1').set({
    orderId: 'snl_ref_1',
    email: 'aryan@example.com',
    customerName: 'Aryan Sharma',
    reason: 'Accidental double charge',
    requestedAt: '2026-12-10T10:00:00.000Z',
    status: 'requested',
  });

  // 1) accept_refund personalizes {name} and preserves original reason/requestedAt
  const rAccept = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: {
        action: 'accept_refund',
        orderId: 'snl_ref_1',
        customerName: 'Aryan Sharma',
        adminMessage:
          'Hi {name}, your refund request has been accepted! Please wait 24 hours.',
      },
    }),
    rAccept
  );
  assert.equal(rAccept.statusCode, 200);
  assert.match(rAccept.body.adminMessage, /^Hi Aryan Sharma,/);
  const reqAfterAccept = (
    await mockDb.collection('refund_requests').doc('snl_ref_1').get()
  ).data();
  assert.equal(reqAfterAccept.reason, 'Accidental double charge');
  assert.equal(reqAfterAccept.requestedAt, '2026-12-10T10:00:00.000Z');

  // 2) trigger_cashfree_refund on snl_ resolves cf_order_for_snl_1 and sends personalized UPI message
  const origFetch = global.fetch;
  try {
    let cfRefundUrl = null;
    global.fetch = async (url, opts = {}) => {
      if (url.endsWith('/orders/cf_order_for_snl_1/refunds') && opts.method === 'POST') {
        cfRefundUrl = url;
        return {
          ok: true,
          status: 200,
          json: async () => ({
            refund_id: 'snref_snl_ref_1_full',
            refund_status: 'SUCCESS',
          }),
        };
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const rCfRef = createRes();
    await adminHandler(
      createRawReq({
        method: 'POST',
        headers: { authorization: 'Bearer admin-token' },
        body: {
          action: 'trigger_cashfree_refund',
          orderId: 'snl_ref_1',
          amountInr: 9,
          customerName: 'Aryan Sharma',
          refundNote:
            'Hi {name}, your refund has been sent! Check your bank account and UPI app.',
        },
      }),
      rCfRef
    );
    assert.equal(rCfRef.statusCode, 200);
    assert.match(cfRefundUrl, /\/orders\/cf_order_for_snl_1\/refunds$/);
    assert.match(rCfRef.body.adminMessage, /^Hi Aryan Sharma,/);
  } finally {
    global.fetch = origFetch;
  }

  // 3) delete_transaction refuses REFUNDED order (409), allows FAILED duplicate
  const rDelRefunded = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: { action: 'delete_transaction', orderId: 'snl_ref_1' },
    }),
    rDelRefunded
  );
  assert.equal(rDelRefunded.statusCode, 409);

  await fbHelper.recordOrderAttempt({
    orderId: 'sn_dup_failed_1',
    email: 'aryan@example.com',
    status: 'FAILED',
    amountInr: 9,
  });
  const rDelFailed = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: { action: 'delete_transaction', orderId: 'sn_dup_failed_1' },
    }),
    rDelFailed
  );
  assert.equal(rDelFailed.statusCode, 200);
  const failedAfter = await mockDb
    .collection('payment_transactions')
    .doc('sn_dup_failed_1')
    .get();
  assert.equal(failedAfter.exists, false);
});

test('Pro Gift Tickets: activate, claim (idempotent), exclude from revenue, and deactivate blocks claim', async () => {
  // 1) Admin activates a 30-day Pro gift ticket for friend@example.com
  const rAct = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: {
        action: 'activate_pro_gift',
        email: 'friend@example.com',
        plan: 'monthly_30d',
        note: 'Enjoy free Pro!',
      },
    }),
    rAct
  );
  assert.equal(rAct.statusCode, 200);
  assert.equal(rAct.body.ticket.status, 'pending');

  // 2) User fetches pending ticket via GET /api/claim-pro-gift
  const rGetPending = createRes();
  await claimGiftHandler(
    createRawReq({
      method: 'GET',
      headers: { authorization: 'Bearer gift-user-token' },
    }),
    rGetPending
  );
  assert.equal(rGetPending.statusCode, 200);
  assert.equal(rGetPending.body.ticket.status, 'pending');
  assert.equal(rGetPending.body.ticket.note, 'Enjoy free Pro!');

  // 3) Admin deactivates ticket -> user can no longer see or claim it
  const rDeact = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: {
        action: 'deactivate_pro_gift',
        email: 'friend@example.com',
      },
    }),
    rDeact
  );
  assert.equal(rDeact.statusCode, 200);
  assert.equal(rDeact.body.status, 'deactivated');

  const rGetDeact = createRes();
  await claimGiftHandler(
    createRawReq({
      method: 'GET',
      headers: { authorization: 'Bearer gift-user-token' },
    }),
    rGetDeact
  );
  assert.equal(rGetDeact.statusCode, 200);
  assert.equal(rGetDeact.body.ticket, null);

  const rClaimDeact = createRes();
  await claimGiftHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer gift-user-token' },
    }),
    rClaimDeact
  );
  assert.equal(rClaimDeact.statusCode, 409);
  assert.equal(rClaimDeact.body.deactivated, true);

  // 4) Admin re-activates -> user claims successfully & idempotently; not counted as paid revenue
  const rReact = createRes();
  await adminHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer admin-token' },
      body: {
        action: 'activate_pro_gift',
        email: 'friend@example.com',
        plan: 'custom',
        durationDays: 14,
      },
    }),
    rReact
  );
  assert.equal(rReact.statusCode, 200);

  const rClaim1 = createRes();
  await claimGiftHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer gift-user-token' },
    }),
    rClaim1
  );
  assert.equal(rClaim1.statusCode, 200);
  assert.equal(rClaim1.body.claimed, true);

  const rClaim2 = createRes();
  await claimGiftHandler(
    createRawReq({
      method: 'POST',
      headers: { authorization: 'Bearer gift-user-token' },
    }),
    rClaim2
  );
  assert.equal(rClaim2.statusCode, 200);
  assert.equal(rClaim2.body.alreadyClaimed, true);

  const ent = (
    await mockDb.collection('pro_entitlements').doc('friend@example.com').get()
  ).data();
  assert.equal(ent.status, 'active');
  assert.equal(ent.durationDays, 14);
  assert.equal(ent.amountInr, 0);

  const rDash = createRes();
  await adminHandler(
    createRawReq({
      method: 'GET',
      headers: { authorization: 'Bearer admin-token' },
    }),
    rDash
  );
  assert.equal(rDash.statusCode, 200);
  assert.equal(rDash.body.summary.successCount, 0);
  assert.equal(rDash.body.giftTickets[0].status, 'claimed');
});
