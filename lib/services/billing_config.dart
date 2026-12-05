/// SuperProfile digital product checkout URLs for each Slide Notes Pro tier.
class BillingConfig {
  BillingConfig._();

  static const String superProfile30DaysUrl =
      'https://superprofile.bio/vp/slidenotes-pro-30d';

  // Add the Quarterly & Annual SuperProfile links here once created:
  static const String superProfileQuarterlyUrl = '';
  static const String superProfileAnnualUrl = '';

  static String? checkoutUrlForTier({
    required String tierId,
    String? userEmail,
  }) {
    String raw;
    switch (tierId) {
      case 'monthly_30d':
        raw = superProfile30DaysUrl;
        break;
      case 'quarterly':
        raw = superProfileQuarterlyUrl;
        break;
      case 'annual':
        raw = superProfileAnnualUrl;
        break;
      default:
        raw = '';
    }
    if (raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'https') return null;

    if (userEmail != null && userEmail.trim().isNotEmpty) {
      final qp = Map<String, String>.from(uri.queryParameters);
      qp['email'] = userEmail.trim().toLowerCase();
      return uri.replace(queryParameters: qp).toString();
    }
    return uri.toString();
  }
}
