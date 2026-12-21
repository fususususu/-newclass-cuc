import 'package:http/http.dart' as http;

/// 非 IO 平台（Web 等）无 HttpClient 建连超时可设，走默认客户端，
/// 由 CookieSession 的请求总时限兜底。
http.Client createEduHttpClient() => http.Client();
