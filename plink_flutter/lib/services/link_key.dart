/// What a link points to, ignoring how it was shared: the same product,
/// video or page gives the same key whatever tracking its URL carries.
/// Only for comparing links; it isn't always a working address.
String linkKey(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return url.trim();
  final host = uri.host.toLowerCase().replaceFirst(
    RegExp(r'^(www|m|mobile|smile)\.'),
    '',
  );
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  String? id(String pattern) => RegExp(pattern).firstMatch(path)?.group(1);

  if (RegExp(r'^amazon\.').hasMatch(host)) {
    final asin = id(r'/(?:dp|gp/aw/d|gp/product|d)/([A-Za-z0-9]{10})(?=/|$)');
    if (asin != null) return '$host/dp/${asin.toUpperCase()}';
  }
  if (host == 'youtu.be' && path.length > 1) {
    return 'youtube.com/${path.substring(1)}';
  }
  if (host == 'youtube.com') {
    final video = _query(uri)['v'] ?? id(r'^/(?:shorts|live|embed)/([^/]+)');
    if (video != null) return 'youtube.com/$video';
  }
  if (host.endsWith('etsy.com')) {
    final listing = id(r'/listing/(\d+)');
    if (listing != null) return 'etsy.com/listing/$listing';
  }
  if (host == 'instagram.com') {
    final post = id(r'/(?:p|reel|reels|tv)/([^/]+)');
    if (post != null) return 'instagram.com/$post';
  }

  final query = [
    for (final MapEntry(:key, :value) in _query(uri).entries)
      if (!_tracking.hasMatch(key.toLowerCase())) '$key=$value',
  ]..sort();
  // Single-page apps keep the page in the fragment; elsewhere it's a
  // position on the same page.
  final fragment = uri.hasFragment && RegExp(r'^[!/]').hasMatch(uri.fragment)
      ? '#${uri.fragment}'
      : '';
  return '$host$path${query.isEmpty ? '' : '?${query.join('&')}'}$fragment';
}

/// Query parameters, or none if they're malformed.
Map<String, String> _query(Uri uri) {
  try {
    return uri.queryParameters;
  } on FormatException {
    return const {};
  } on ArgumentError {
    return const {};
  }
}

/// Parameters that say where a click came from, never what the page is.
final _tracking = RegExp(
  r'^(utm_.*|ga_.*|hv.*|pd_rd_.*|pf_rd_.*|_branch.*|fbclid|gclid|gbraid|'
  r'wbraid|msclkid|mc_cid|mc_eid|igsh|igshid|epik|srsltid|_pos|_sid|_ss|'
  r'_psq|_fid)$',
);
