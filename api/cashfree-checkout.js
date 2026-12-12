const crypto = require('crypto');

function jsLiteral(value) {
  return JSON.stringify(value)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
}

function setSecurityHeaders(res, nonce) {
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'SAMEORIGIN');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader(
    'Content-Security-Policy',
    [
      "default-src 'none'",
      "style-src 'self' 'unsafe-inline' https://*.cashfree.com",
      `script-src 'nonce-${nonce}' https://sdk.cashfree.com https://*.cashfree.com`,
      "connect-src 'self' https://*.cashfree.com",
      "frame-src 'self' https://*.cashfree.com",
      "child-src 'self' https://*.cashfree.com",
      "img-src 'self' data: https: https://*.cashfree.com",
      "font-src 'self' data: https://*.cashfree.com",
      "base-uri 'none'",
      "form-action 'self' https://*.cashfree.com",
    ].join('; ')
  );
}

module.exports = async function handler(req, res) {
  const query = req.query || {};
  const returned = query.returned === '1' || query.returned === 'true';
  const orderId = String(query.order_id || query.orderId || '').replace(
    /[^a-zA-Z0-9_-]/g,
    ''
  );
  const linkUrl = String(query.linkUrl || '').trim();
  const sessionId = String(
    query.sessionId || query.payment_session_id || ''
  ).trim();
  const amount = String(query.amount || '').replace(/[^0-9]/g, '');
  const env =
    (process.env.CASHFREE_ENV || 'production').trim().toLowerCase() === 'sandbox'
      ? 'sandbox'
      : 'production';

  if (
    !returned &&
    linkUrl &&
    /^https:\/\/payments(-test)?\.cashfree\.com\/[^\r\n]+$/.test(linkUrl)
  ) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.writeHead(302, { Location: linkUrl });
    return res.end();
  }

  const nonce = crypto.randomBytes(16).toString('base64');
  setSecurityHeaders(res, nonce);

  if (returned) {
    return res.status(200).send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Checking Payment — Slide Notes</title>
  <style>
    body {
      margin: 0; font-family: system-ui, -apple-system, sans-serif;
      background: #0C0D11; color: #F4F5F8;
      display: flex; align-items: center; justify-content: center;
      min-height: 100vh; text-align: center; padding: 24px;
    }
    .card {
      max-width: 360px; width: 100%; background: #14151C;
      border: 1px solid #262836; border-radius: 22px; padding: 28px 22px;
    }
    .dot {
      width: 48px; height: 48px; margin: 0 auto 14px; border-radius: 16px;
      background: rgba(148,163,184,0.16); color: #CBD5E1;
      display: flex; align-items: center; justify-content: center; font-size: 22px;
    }
    .dot.ok { background: rgba(34,197,94,0.16); color: #22C55E; }
    .dot.warn { background: rgba(245,158,11,0.16); color: #FBBF24; }
    .dot.err { background: rgba(239,68,68,0.16); color: #F87171; }
    h2 { margin: 0 0 8px; font-size: 19px; }
    p { margin: 0; font-size: 13.5px; color: #A7A9B7; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="card">
    <div class="dot" id="statusIcon">&#8987;</div>
    <h2 id="statusTitle">Checking your payment...</h2>
    <p id="statusMsg">Verifying your payment automatically with Cashfree...</p>
  </div>
  <script nonce="${nonce}">
    (function () {
      var oid = ${jsLiteral(orderId)};
      var iconEl = document.getElementById('statusIcon');
      var titleEl = document.getElementById('statusTitle');
      var msgEl = document.getElementById('statusMsg');

      function setUi(state, icon, title, msg) {
        iconEl.className = 'dot' + (state ? ' ' + state : '');
        iconEl.textContent = icon;
        titleEl.textContent = title;
        msgEl.textContent = msg;
      }

      if (!oid) {
        setUi('warn', '!', 'Missing Order Reference', 'Please close this view and tap Verify Payment inside Slide Notes.');
        return;
      }

      fetch('/api/cashfree-verify', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ orderId: oid })
      })
        .then(function (r) {
          return r.json().then(function (d) {
            if (!r.ok) {
              throw new Error((d && d.error) || 'Verification failed');
            }
            return d;
          });
        })
        .then(function (d) {
          var st = String((d && d.orderStatus) || '').toUpperCase();
          if (d && d.paid) {
            document.title = 'Payment Confirmed — Slide Notes';
            setUi('ok', '✓', 'Payment Confirmed', 'Your Pro pass is active! Close this view if Slide Notes does not return automatically.');
          } else if (d && d.refunded) {
            document.title = 'Payment Refunded — Slide Notes';
            setUi('warn', '↺', 'Payment Refunded', 'This order has been refunded. Return to Slide Notes for details.');
          } else if (st === 'FAILED' || st === 'CANCELLED' || st === 'EXPIRED' || st === 'USER_DROPPED' || st === 'TERMINATED' || st === 'VOID') {
            document.title = 'Payment Not Completed — Slide Notes';
            setUi('err', '✕', 'Payment Not Completed', 'Payment was not completed (' + st + '). Close this view and try again in Slide Notes.');
          } else {
            document.title = 'Payment Pending — Slide Notes';
            setUi('warn', '…', 'Verification Pending', 'You can now close this sheet and tap Verify Payment in Slide Notes.');
          }
        })
        .catch(function () {
          document.title = 'Verification Error — Slide Notes';
          setUi('err', '!', 'Could Not Verify Yet', 'Could not reach the verification server. Close this sheet and tap Verify Payment in Slide Notes.');
        });
    })();
  </script>
</body>
</html>`);
  }

  if (!/^[A-Za-z0-9_\-=.]{10,600}$/.test(sessionId)) {
    return res.status(400).send(`<!DOCTYPE html>
<html><body style="font-family:sans-serif;padding:32px;text-align:center;">
  <h3>Invalid or Missing Checkout Session</h3>
  <p>Please go back to Slide Notes and tap Continue again.</p>
</body></html>`);
  }

  return res.status(200).send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
  <title>Slide Notes UPI Checkout</title>
  <script src="https://sdk.cashfree.com/js/v3/cashfree.js"></script>
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: system-ui, -apple-system, sans-serif;
      background: #0C0D11;
      color: #F4F5F8;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      padding: 24px;
      text-align: center;
    }
    .loader {
      width: 36px; height: 36px; border-radius: 50%;
      border: 3px solid rgba(34,197,94,0.22);
      border-top-color: #22C55E;
      animation: spin 0.8s linear infinite;
      margin: 0 auto 14px;
    }
    @keyframes spin { to { transform: rotate(360deg); } }
    h3 { margin: 0 0 6px; font-size: 17px; }
    p { margin: 0; font-size: 13px; color: #A7A9B7; }
    .err {
      margin-top: 14px; padding: 12px 16px; border-radius: 12px;
      background: rgba(239,68,68,0.14); color: #FCA5A5;
      font-size: 13px; display: none; max-width: 340px;
    }
  </style>
</head>
<body>
  <div class="loader" id="spinner"></div>
  <h3>Opening UPI Checkout${amount ? ` (&#8377;${amount})` : ''}</h3>
  <p>Select Google Pay, PhonePe, Paytm, or scan UPI QR...</p>
  <div class="err" id="errBox"></div>

  <script nonce="${nonce}">
    (function launchCheckout() {
      try {
        var cashfree = Cashfree({ mode: ${jsLiteral(env)} });
        cashfree.checkout({
          paymentSessionId: ${jsLiteral(sessionId)},
          redirectTarget: '_self'
        }).then(function (result) {
          if (result && result.error) {
            document.getElementById('spinner').style.display = 'none';
            var box = document.getElementById('errBox');
            box.style.display = 'block';
            box.textContent = result.error.message || 'Could not start Cashfree checkout.';
          }
        });
      } catch (e) {
        document.getElementById('spinner').style.display = 'none';
        var box = document.getElementById('errBox');
        box.style.display = 'block';
        box.textContent = (e && e.message) ? e.message : 'Checkout initialization error';
      }
    })();
  </script>
</body>
</html>`);
};
