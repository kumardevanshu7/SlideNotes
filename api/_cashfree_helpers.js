const {
  CF_API_VERSION,
  FAILED_ORDER_STATES,
  ACTIVE_REFUND_STATES,
  getCashfreeConfig,
  resolvePlanMeta,
  recordOrderAttempt,
  grantProEntitlement,
  revokeProEntitlement,
  fetchCashfreeOrderRefunds,
  fetchCashfreeLinkOrdersAndRefunds,
} = require('./_firebase_admin');

async function verifyCashfreeLink(linkId, dbOverride = null) {
  const { appId, secretKey, baseUrl } = getCashfreeConfig();
  if (!appId || !secretKey) {
    const err = new Error('Missing Cashfree credentials');
    err.statusCode = 500;
    throw err;
  }

  const linkRes = await fetch(`${baseUrl}/links/${encodeURIComponent(linkId)}`, {
    method: 'GET',
    headers: {
      'x-api-version': CF_API_VERSION,
      'x-client-id': appId,
      'x-client-secret': secretKey,
    },
  });
  const linkObj = await linkRes.json();
  if (!linkRes.ok) {
    return {
      httpStatus: linkRes.status || 502,
      body: {
        ok: false,
        paid: false,
        error: linkObj.message || 'Could not verify Cashfree payment link',
      },
    };
  }

  const linkStatus = String(linkObj.link_status || '').toUpperCase();
  const canonicalLinkId = linkObj.link_id || linkId;
  const email = String(
    (linkObj.link_notes && linkObj.link_notes.email) ||
      (linkObj.customer_details && linkObj.customer_details.customer_email) ||
      ''
  )
    .trim()
    .toLowerCase();
  const meta = resolvePlanMeta({
    tierId: linkObj.link_notes && linkObj.link_notes.plan,
    amountInr: Number(linkObj.link_amount) || 0,
    hint: linkObj.link_purpose || '',
  });

  // Fail closed if Cashfree link orders / refunds check fails
  const { linkedPaidOrder, cfOrderId, activeRefund } =
    await fetchCashfreeLinkOrdersAndRefunds(linkId);

  let linkPaymentMethod = 'UPI';
  let linkCfPaymentId = cfOrderId || null;

  if (linkedPaidOrder && linkedPaidOrder.order_id) {
    try {
      const pRes = await fetch(
        `${baseUrl}/orders/${encodeURIComponent(linkedPaidOrder.order_id)}/payments`,
        {
          method: 'GET',
          headers: {
            'x-api-version': CF_API_VERSION,
            'x-client-id': appId,
            'x-client-secret': secretKey,
          },
        }
      );
      if (pRes.ok) {
        const pList = await pRes.json();
        const successPay = Array.isArray(pList)
          ? pList.find(
              (p) => String(p.payment_status || '').toUpperCase() === 'SUCCESS'
            ) || pList[0]
          : null;
        if (successPay) {
          linkPaymentMethod = String(
            successPay.payment_group || 'UPI'
          ).toUpperCase();
          linkCfPaymentId = successPay.cf_payment_id || linkCfPaymentId;
        }
      }
    } catch (payErr) {
      console.warn('Could not fetch link payment details:', payErr?.message);
    }
  }

  if (activeRefund) {
    await revokeProEntitlement(
      {
        email,
        orderId: canonicalLinkId,
        refundId: activeRefund.refund_id,
        refundAmount: activeRefund.refund_amount,
      },
      dbOverride
    );
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
      },
    };
  }

  const linkIsPaid =
    linkStatus === 'PAID' ||
    linkedPaidOrder != null ||
    (Number(linkObj.link_amount_paid || 0) >= Number(linkObj.link_amount || 1) &&
      Number(linkObj.link_amount || 0) > 0);

  if (!linkIsPaid) {
    const mappedStatus = FAILED_ORDER_STATES.has(linkStatus)
      ? 'FAILED'
      : 'PENDING';
    try {
      await recordOrderAttempt(
        {
          orderId: canonicalLinkId,
          email,
          customerName:
            linkObj.customer_details && linkObj.customer_details.customer_name,
          customerPhone:
            linkObj.customer_details && linkObj.customer_details.customer_phone,
          plan: meta.plan,
          productTitle: `Slide Notes ${meta.title}`,
          amountInr: Number(linkObj.link_amount) || meta.amountInr,
          durationDays: meta.durationDays,
          status: mappedStatus,
          failureReason:
            mappedStatus === 'FAILED' ? `Link ${linkStatus}` : null,
        },
        dbOverride
      );
    } catch (logErr) {
      console.warn('Could not record pending link status:', logErr?.message);
    }
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        orderStatus: linkStatus,
      },
    };
  }

  const granted = await grantProEntitlement(
    {
      email,
      plan: meta.plan,
      durationDays: meta.durationDays,
      amountInr: Number(linkObj.link_amount) || meta.amountInr,
      orderId: canonicalLinkId,
      productTitle: `Slide Notes ${meta.title}`,
      source: 'cashfree',
      paymentMethod: linkPaymentMethod,
      cfPaymentId: linkCfPaymentId,
      cfOrderId,
    },
    dbOverride
  );

  if (granted.refunded) {
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
      },
    };
  }

  return {
    httpStatus: 200,
    body: {
      ok: true,
      paid: true,
      orderStatus: 'PAID',
      entitlement: granted,
    },
  };
}

async function verifyCashfreePgOrder(orderId, dbOverride = null) {
  const { appId, secretKey, baseUrl } = getCashfreeConfig();
  if (!appId || !secretKey) {
    const err = new Error('Missing Cashfree credentials');
    err.statusCode = 500;
    throw err;
  }

  const cfRes = await fetch(
    `${baseUrl}/orders/${encodeURIComponent(orderId)}`,
    {
      method: 'GET',
      headers: {
        'x-api-version': CF_API_VERSION,
        'x-client-id': appId,
        'x-client-secret': secretKey,
      },
    }
  );
  const order = await cfRes.json();

  if (!cfRes.ok) {
    return {
      httpStatus: cfRes.status || 502,
      body: {
        ok: false,
        paid: false,
        error: order.message || 'Could not verify Cashfree order',
      },
    };
  }

  // If this PG order originated from a Payment Link (`snl_...`), route through link verification
  // to avoid creating duplicate transactions for the same Payment Link payment.
  const linkedId =
    (order.order_tags && (order.order_tags.link_id || order.order_tags.cf_link_id)) ||
    order.link_id ||
    '';
  if (typeof linkedId === 'string' && linkedId.startsWith('snl_')) {
    return verifyCashfreeLink(linkedId, dbOverride);
  }

  const orderStatus = String(order.order_status || '').toUpperCase();
  const canonicalOrderId = order.order_id || orderId;
  const orderEmail = String(
    (order.order_tags && order.order_tags.email) ||
      (order.customer_details && order.customer_details.customer_email) ||
      ''
  )
    .trim()
    .toLowerCase();
  const orderMeta = resolvePlanMeta({
    tierId: order.order_tags && order.order_tags.plan,
    amountInr: Number(order.order_amount) || 0,
    hint: order.order_note || '',
  });

  if (orderStatus !== 'PAID') {
    const mapped = FAILED_ORDER_STATES.has(orderStatus) ? 'FAILED' : 'PENDING';
    try {
      await recordOrderAttempt(
        {
          orderId: canonicalOrderId,
          email: orderEmail,
          customerName:
            order.customer_details && order.customer_details.customer_name,
          customerPhone:
            order.customer_details && order.customer_details.customer_phone,
          plan: orderMeta.plan,
          productTitle: `Slide Notes ${orderMeta.title}`,
          amountInr: Number(order.order_amount) || orderMeta.amountInr,
          durationDays: orderMeta.durationDays,
          status: mapped,
          failureReason:
            mapped === 'FAILED' ? `Order ${orderStatus}` : null,
        },
        dbOverride
      );
    } catch (logErr) {
      console.warn('Could not record pending order status:', logErr?.message);
    }
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        orderStatus,
      },
    };
  }

  // Fail closed if refunds lookup fails so refunded orders can never be granted
  const { activeRefund } = await fetchCashfreeOrderRefunds(canonicalOrderId);
  if (activeRefund) {
    await revokeProEntitlement(
      {
        email: orderEmail,
        orderId: canonicalOrderId,
        refundId: activeRefund.refund_id,
        refundAmount: activeRefund.refund_amount,
      },
      dbOverride
    );
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
      },
    };
  }

  const granted = await grantProEntitlement(
    {
      email: orderEmail,
      plan: orderMeta.plan,
      durationDays: orderMeta.durationDays,
      amountInr: Number(order.order_amount) || orderMeta.amountInr,
      orderId: canonicalOrderId,
      productTitle: `Slide Notes ${orderMeta.title}`,
      source: 'cashfree',
    },
    dbOverride
  );

  if (granted.refunded) {
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
      },
    };
  }

  return {
    httpStatus: 200,
    body: {
      ok: true,
      paid: true,
      orderStatus,
      entitlement: granted,
    },
  };
}

async function verifyCashfreeOrderOrLink(orderId, dbOverride = null) {
  const cleanId = String(orderId || '').trim();
  if (!cleanId) {
    return {
      httpStatus: 400,
      body: { ok: false, error: 'Missing orderId' },
    };
  }
  if (cleanId.startsWith('snl_')) {
    return verifyCashfreeLink(cleanId, dbOverride);
  }
  return verifyCashfreePgOrder(cleanId, dbOverride);
}

async function processVerifiedCashfreeWebhook(body, dbOverride = null) {
  const webhookRefund = body && body.data && body.data.refund;
  const webhookOrderId =
    (body && body.data && body.data.link_id) ||
    (webhookRefund && webhookRefund.order_id) ||
    (body && body.data && body.data.order && body.data.order.order_id);

  const webhookPayment = body && body.data && body.data.payment;
  const webhookType = String((body && body.type) || '').toUpperCase();
  const webhookPaymentStatus = String(
    (webhookPayment && webhookPayment.payment_status) || ''
  ).toUpperCase();

  if (
    webhookRefund &&
    ACTIVE_REFUND_STATES.has(String(webhookRefund.refund_status || '').toUpperCase())
  ) {
    if (!webhookRefund.order_id) {
      return {
        httpStatus: 400,
        body: { ok: false, error: 'Missing order_id in refund webhook' },
      };
    }
    // Confirm refund status directly from Cashfree before revoking
    const { activeRefund } = await fetchCashfreeOrderRefunds(
      webhookRefund.order_id
    );
    if (!activeRefund) {
      return {
        httpStatus: 200,
        body: {
          ok: true,
          ignored: true,
          reason: 'No active refund found on Cashfree',
        },
      };
    }
    const revoked = await revokeProEntitlement(
      {
        orderId: webhookRefund.order_id,
        refundId: activeRefund.refund_id || webhookRefund.refund_id,
        refundAmount:
          activeRefund.refund_amount != null
            ? activeRefund.refund_amount
            : webhookRefund.refund_amount,
      },
      dbOverride
    );
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        refunded: true,
        orderStatus: 'REFUNDED',
        ...revoked,
      },
    };
  }

  if (
    webhookOrderId &&
    (webhookType.includes('FAILED') ||
      webhookType.includes('DROPPED') ||
      webhookPaymentStatus === 'FAILED' ||
      webhookPaymentStatus === 'USER_DROPPED')
  ) {
    try {
      const email = String(
        (body.data &&
          body.data.customer_details &&
          body.data.customer_details.customer_email) ||
          ''
      )
        .trim()
        .toLowerCase();
      await recordOrderAttempt(
        {
          orderId: webhookOrderId,
          email,
          status: 'FAILED',
          paymentMethod:
            webhookPayment && webhookPayment.payment_group
              ? String(webhookPayment.payment_group).toUpperCase()
              : null,
          cfPaymentId: webhookPayment && webhookPayment.cf_payment_id,
          failureReason:
            (webhookPayment && webhookPayment.payment_message) ||
            webhookPaymentStatus ||
            webhookType,
        },
        dbOverride
      );
    } catch (logErr) {
      console.warn('Could not record failed webhook event:', logErr?.message);
    }
    return {
      httpStatus: 200,
      body: {
        ok: true,
        paid: false,
        orderStatus: 'FAILED',
      },
    };
  }

  if (!webhookOrderId) {
    return {
      httpStatus: 400,
      body: { ok: false, error: 'Missing webhook orderId' },
    };
  }

  return verifyCashfreeOrderOrLink(webhookOrderId, dbOverride);
}

module.exports = {
  verifyCashfreeOrderOrLink,
  processVerifiedCashfreeWebhook,
};
