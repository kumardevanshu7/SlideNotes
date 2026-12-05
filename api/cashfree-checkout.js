module.exports = async function handler(req, res) {
  const query = req.query || {};
  const returned = query.returned === '1' || query.returned === 'true';
  const orderId = String(query.order_id || query.orderId || '').replace(/[^a-zA-Z0-9_-]/g, '');
  const linkUrl = String(query.linkUrl || '').trim();
  const sessionId = String(query.sessionId || query.payment_session_id || '').trim();
  const amount = String(query.amount || '').replace(/[^0-9]/g, '');
  const env = (process.env.CASHFREE_ENV || 'production').trim().toLowerCase() === 'sandbox'
    ? 'sandbox'
    : 'production';

  if (
    !returned &&
    linkUrl &&
    (linkUrl.startsWith('https://payments.cashfree.com/') ||
      linkUrl.startsWith('https://payments-test.cashfree.com/'))
  ) {
    res.setHeader('Cache-Control', 'no-store');
    res.writeHead(302, { Location: linkUrl });
    return res.end();
  }

  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');

  if (returned) {
    return res.status(200).send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Payment Complete — Slide Notes</title>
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
      background: rgba(34,197,94,0.16); color: #22C55E;
      display: flex; align-items: center; justify-content: center; font-size: 24px;
    }
    h2 { margin: 0 0 8px; font-size: 19px; }
    p { margin: 0; font-size: 13.5px; color: #A7A9B7; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="card">
    <div class="dot">&#10003;</div>
    <h2>Returning to Slide Notes</h2>
    <p id="statusMsg">Verifying your payment automatically...</p>
  </div>
  <script>
    (function () {
      var oid = ${JSON.stringify(orderId)};
      if (oid) {
        fetch('/api/cashfree-verify', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: oid })
        })
          .then(function (r) { return r.json(); })
          .then(function (d) {
            var el = document.getElementById('statusMsg');
            if (d && d.paid) {
              el.textContent = 'Payment confirmed! Close this view if Slide Notes does not return automatically.';
            } else {
              el.textContent = 'You can now close this sheet and tap Verify Payment in Slide Notes.';
            }
          })
          .catch(function () {});
      }
    })();
  </script>
</body>
</html>`);
  }

  if (!sessionId) {
    return res.status(400).send(`<!DOCTYPE html>
<html><body style="font-family:sans-serif;padding:32px;text-align:center;">
  <h3>Missing Checkout Session</h3>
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

  <script>
    (function launchCheckout() {
      try {
        var cashfree = Cashfree({ mode: ${JSON.stringify(env)} });
        cashfree.checkout({
          paymentSessionId: ${JSON.stringify(sessionId)},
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
