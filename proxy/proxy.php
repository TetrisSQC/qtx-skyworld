<?php
// Same-origin proxy for the online services that send no CORS headers
// (src/proxy.js has the same rules; keep both in step). The client names a
// service and its parameters; the URL is built here, so nothing else can be
// reached. Answers are kept in the temp folder for the service's time.
//   proxy.php?s=metar&bbox=S,W,N,E   aviationweather.gov METARs (JSON)
//   proxy.php?s=adsb&lat=..&lon=..&r=NM   adsb.lol aircraft near a point (JSON)
//   proxy.php?s=snow&y=YYYY&d=DDD    NSIDC IMS 4 km snow map (gzip)
// PHP 7.4+ with curl.

function fail($code, $msg) {
  http_response_code($code);
  header('Content-Type: text/plain; charset=utf-8');
  echo $msg, "\n";
  exit;
}

function num($v, $lo, $hi) {
  if (!is_string($v) || !preg_match('/^-?\d{1,4}(\.\d{1,6})?$/', $v)) return null;
  $x = (float)$v;
  return ($x >= $lo && $x <= $hi) ? $x : null;
}

function target($s, $p) {
  switch ($s) {
    case 'metar':
      $b = isset($p['bbox']) && is_string($p['bbox']) ? explode(',', $p['bbox']) : [];
      if (count($b) !== 4) return null;
      $v = [num($b[0], -90, 90), num($b[1], -180, 180), num($b[2], -90, 90), num($b[3], -180, 180)];
      if (in_array(null, $v, true)) return null;
      [$s_, $w, $n, $e] = $v;
      if ($n <= $s_ || $e <= $w || $n - $s_ > 5 || $e - $w > 10) return null;
      return ['https://aviationweather.gov/api/data/metar?bbox=' . implode(',', $b) . '&format=json', 300, 'application/json'];
    case 'adsb':
      $lat = num($p['lat'] ?? null, -90, 90);
      $lon = num($p['lon'] ?? null, -180, 180);
      $r = num($p['r'] ?? null, 1, 250);
      if ($lat === null || $lon === null || $r === null) return null;
      return ['https://api.adsb.lol/v2/point/' . $p['lat'] . '/' . $p['lon'] . '/' . round($r), 4, 'application/json'];
    case 'snow':
      $y = num($p['y'] ?? null, 2004, 2100);
      $d = num($p['d'] ?? null, 1, 366);
      if ($y === null || $d === null || floor($y) != $y || floor($d) != $d) return null;
      $ddd = str_pad((string)(int)$d, 3, '0', STR_PAD_LEFT);
      return ['https://noaadata.apps.nsidc.org/NOAA/G02156/4km/' . (int)$y . '/ims' . (int)$y . $ddd . '_00UTC_4km_v1.3.asc.gz', 86400, 'application/gzip'];
  }
  return null;
}

if ($_SERVER['REQUEST_METHOD'] !== 'GET') fail(405, 'GET only');
$t = target($_GET['s'] ?? '', $_GET);
if (!$t) fail(403, 'not an allowed service request');
[$url, $ttl, $type] = $t;

$dir = sys_get_temp_dir() . '/skyworld-proxy';
if (!is_dir($dir)) @mkdir($dir, 0700, true);
$file = $dir . '/' . sha1($url);
if (is_file($file) && time() - filemtime($file) < $ttl) {
  header("Content-Type: $type");
  header("Cache-Control: max-age=$ttl");
  readfile($file);
  exit;
}

$ch = curl_init($url);
curl_setopt_array($ch, [
  CURLOPT_RETURNTRANSFER => true,
  CURLOPT_FOLLOWLOCATION => false,
  CURLOPT_CONNECTTIMEOUT => 6,
  CURLOPT_TIMEOUT => 20,
  CURLOPT_USERAGENT => 'SkyWorld-Proxy/1.0',
  CURLOPT_HTTPHEADER => ['Accept: */*'],
]);
$body = curl_exec($ch);
$code = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
curl_close($ch);
if ($body === false || $code < 200 || $code >= 300) {
  // an old copy is better than nothing
  if (is_file($file)) {
    header("Content-Type: $type");
    header('Cache-Control: no-cache');
    readfile($file);
    exit;
  }
  fail(502, 'upstream ' . ($code ?: 'unreachable'));
}
@file_put_contents($file . '.tmp', $body) && @rename($file . '.tmp', $file);
header("Content-Type: $type");
header("Cache-Control: max-age=$ttl");
echo $body;
