<?php
// Same-origin proxy for FlightGear's aircraft mirrors (they send no CORS
// headers). src/fg/proxy.js `fgAllowed` has the same rules; keep both in step.
//   fgproxy.php?url=<mirror URL>   GET or HEAD, one byte Range passed through
// Only the 2020 aircraft collection's .xml/.zip/.png/.jpg on the four mirrors;
// catalog.xml is kept a day in the temp folder. PHP 7.4+ with curl.

const MIRRORS = [
  'mirrors.ibiblio.org' => '/flightgear/ftp/Aircraft-2020/',
  'de1mirror.flightgear.org' => '/fgaddon/Aircraft-2020/',
  'us1mirror.flightgear.org' => '/fgaddon/Aircraft-2020/',
  'terrasync.eti.pg.gda.pl' => '/fgaddon/Aircraft-2020/',
];

function fail($code, $msg) {
  http_response_code($code);
  header('Content-Type: text/plain; charset=utf-8');
  echo $msg, "\n";
  exit;
}

function allowed($url) {
  if (!is_string($url) || strpos($url, '%') !== false) return null;
  $u = parse_url($url);
  if (!$u || !isset($u['scheme'], $u['host'], $u['path'])) return null;
  if ($u['scheme'] !== 'https' && $u['scheme'] !== 'http') return null;
  if (isset($u['user']) || isset($u['pass']) || isset($u['port']) || isset($u['query']) || isset($u['fragment'])) return null;
  $host = strtolower($u['host']);
  if (!isset(MIRRORS[$host])) return null;
  $path = preg_replace('#/{2,}#', '/', $u['path']);
  if (strpos($path, MIRRORS[$host]) !== 0 || strpos($path, '/../') !== false || strpos($path, '/./') !== false) return null;
  if (!preg_match('/\.(xml|zip|png|jpe?g)$/i', $path)) return null;
  return "https://$host$path";
}

$method = $_SERVER['REQUEST_METHOD'];
if ($method !== 'GET' && $method !== 'HEAD') fail(405, 'GET or HEAD only');
$target = allowed($_GET['url'] ?? '');
if (!$target) fail(403, 'not a FlightGear mirror file');
$range = $_SERVER['HTTP_RANGE'] ?? '';
if ($range !== '' && !preg_match('/^bytes=\d*-\d*$/', $range)) fail(416, 'one byte range only');

// the catalogue: kept a day
$isCatalog = $range === '' && substr($target, -12) === '/catalog.xml';
$cache = sys_get_temp_dir() . '/skyworld-fg-' . sha1($target) . '.xml';
if ($isCatalog && is_file($cache) && time() - filemtime($cache) < 86400) {
  header('Content-Type: application/xml');
  header('Content-Length: ' . filesize($cache));
  if ($method === 'GET') readfile($cache);
  exit;
}

$pass = ['content-type', 'content-length', 'content-range', 'accept-ranges', 'etag', 'last-modified'];
$status = 0;
$ch = curl_init($target);
$opts = [
  CURLOPT_FOLLOWLOCATION => false,
  CURLOPT_CONNECTTIMEOUT => 10,
  CURLOPT_TIMEOUT => 600,
  CURLOPT_USERAGENT => 'SkyWorld-Proxy/1.0',
  CURLOPT_NOBODY => $method === 'HEAD',
  CURLOPT_HTTPHEADER => $range !== '' ? ["Range: $range"] : [],
  CURLOPT_HEADERFUNCTION => function ($ch, $line) use (&$status, $pass) {
    if (preg_match('#^HTTP/\S+\s+(\d+)#', $line, $m)) {
      $status = (int)$m[1];
      http_response_code($status >= 300 && $status < 400 ? 502 : $status);
    } elseif (strpos($line, ':') !== false) {
      [$k, $v] = explode(':', $line, 2);
      if (in_array(strtolower(trim($k)), $pass, true) && !($status >= 300 && $status < 400)) header(trim($k) . ': ' . trim($v));
    }
    return strlen($line);
  },
];
if ($isCatalog) {
  $opts[CURLOPT_RETURNTRANSFER] = true;
} else {
  $opts[CURLOPT_WRITEFUNCTION] = function ($ch, $data) use (&$status) {
    if ($status >= 300 && $status < 400) return strlen($data);
    echo $data;
    flush();
    return strlen($data);
  };
}
curl_setopt_array($ch, $opts);
$body = curl_exec($ch);
$err = curl_errno($ch);
curl_close($ch);
if ($err && !$status) fail(502, 'mirror unreachable');
if ($isCatalog && $status === 200 && is_string($body)) {
  @file_put_contents($cache, $body);
  echo $body;
}
