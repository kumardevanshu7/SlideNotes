const { getEffectivePricingConfig } = require('./_firebase_admin');

module.exports = async function handler(req, res) {
  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET');
    return res.status(405).json({ ok: false, error: 'Method Not Allowed' });
  }

  try {
    const config = await getEffectivePricingConfig();
    res.setHeader('Cache-Control', 'public, max-age=30, s-maxage=60');
    return res.status(200).json({ ok: true, ...config });
  } catch (err) {
    console.warn('Pricing endpoint error:', err?.message);
    return res.status(500).json({ ok: false, error: 'Failed to load pricing' });
  }
};
