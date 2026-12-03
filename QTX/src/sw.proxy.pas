unit sw.proxy;

// 1:1 port of NativeJS/src/proxy.js
// The online services that send no CORS headers are read through a small
// same-origin proxy: `proxy.php` on the web server (public/proxy.php), and the
// same thing as a Vite middleware under `npm run dev` / `npm run preview`
// (vite.config.js). The client names a service and its parameters, never a
// URL: the proxy builds the URL itself, so it can only ever reach these.
// public/proxy.php repeats these rules.
//
// Services with CORS (Open-Meteo, Nominatim, RainViewer, the map tiles) are
// fetched directly.

interface

uses
  qtx.sysutils, sw.js;

// service -> {url(params) -> target URL or null, ttl: seconds the answer is kept} (JS functions)
function SERVICES: Variant;
// The target URL and how long to keep it, for a service and its query parameters; null if not allowed.
function proxyTarget(service, params: Variant): Variant;
// The proxy's URL for a service (relative to the page, like the app's other files).
function proxyUrl(const service: String; params: Variant; base: String = './proxy.php'): String;
// `fetch` through the proxy (a promise); rejects on HTTP errors.
function proxyFetch(const service: String; params: Variant): Variant; overload;
function proxyFetch(const service: String; params, init: Variant): Variant; overload;

implementation

// a number in [lo, hi] written plainly (up to 4 digits, 6 decimals), else null
function num(v: Variant; lo, hi: Float): Variant;
begin
  if JTypeOf(v) <> 'string' then exit(JNull);
  var ok: Boolean;
  var dl := Chr(36);
  var pat := '^-?\d{1,4}(\.\d{1,6})?' + dl;
  asm @ok = new RegExp(@pat).test(@v); end;
  if not ok then exit(JNull);
  var x := JNum(v);
  if (x >= lo) and (x <= hi) then result := x else result := JNull;
end;

function isInt(v: Variant): Boolean;
begin
  asm @result = Number.isInteger(@v); end;
end;

function metarUrl(p: Variant): Variant;
begin
  var b: Variant := NewArr;
  if JTypeOf(p.bbox) = 'string' then b := p.bbox.split(',');
  if ArrLen(b) <> 4 then exit(JNull);
  var s := num(b[0], -90, 90); var w := num(b[1], -180, 180); var n := num(b[2], -90, 90); var e := num(b[3], -180, 180);
  if IsNullish(s) or IsNullish(w) or IsNullish(n) or IsNullish(e) then exit(JNull);
  if (JNum(n) <= JNum(s)) or (JNum(e) <= JNum(w)) or (JNum(n) - JNum(s) > 5) or (JNum(e) - JNum(w) > 10) then exit(JNull);
  result := 'https://aviationweather.gov/api/data/metar?bbox=' + JStr(b.join(',')) + '&format=json';
end;

function adsbUrl(p: Variant): Variant;
begin
  var lat := num(p.lat, -90, 90); var lon := num(p.lon, -180, 180); var r := num(p.r, 1, 250);
  if IsNullish(lat) or IsNullish(lon) or IsNullish(r) then exit(JNull);
  result := 'https://api.adsb.lol/v2/point/' + JStr(p.lat) + '/' + JStr(p.lon) + '/' + JStr(MathRound(JNum(r)));
end;

function snowUrl(p: Variant): Variant;
begin
  var y := num(p.y, 2004, 2100); var d := num(p.d, 1, 366);
  if IsNullish(y) or IsNullish(d) or (not isInt(y)) or not isInt(d) then exit(JNull);
  var ddd := PadStart(JStr(d), 3, '0');
  result := 'https://noaadata.apps.nsidc.org/NOAA/G02156/4km/' + JStr(y) + '/ims' + JStr(y) + ddd + '_00UTC_4km_v1.3.asc.gz';
end;

var
  gServices: Variant;

function service(ttl: Integer; url: Variant): Variant;
begin
  result := NewObj;
  result.ttl := ttl;
  result.url := url;
end;

function SERVICES: Variant;
begin
  if not Truthy(gServices) then
  begin
    var fm, fa, fs: Variant;
    asm @fm = @metarUrl; @fa = @adsbUrl; @fs = @snowUrl; end;
    gServices := NewObj;
    // aviationweather.gov's METARs in a box (south, west, north, east in degrees)
    gServices.metar := service(300, fm);
    // adsb.lol: the aircraft within r nautical miles of a point
    gServices.adsb := service(4, fa);
    // NSIDC's daily snow and ice map (IMS, 4 km), one day of a year
    gServices.snow := service(86400, fs);
  end;
  result := gServices;
end;

function proxyTarget(service, params: Variant): Variant;
begin
  var svs := SERVICES;
  var own: Boolean;
  asm @own = Object.hasOwn(@svs, @service); end;
  var s: Variant := JNull;
  if own then s := svs[service];
  var url: Variant := JNull;
  if Truthy(s) then url := CallFn(s.url, params);
  if not Truthy(url) then exit(JNull);
  result := NewObj;
  result.url := url;
  result.ttl := s.ttl;
end;

function proxyUrl(const service: String; params: Variant; base: String = './proxy.php'): String;
begin
  asm @result = (@base) + '?' + new URLSearchParams({ s: @service, ...(@params) }); end;
end;

function proxyFetch(const service: String; params: Variant): Variant;
begin
  result := proxyFetch(service, params, Undefined);
end;

function proxyFetch(const service: String; params, init: Variant): Variant;
begin
  var url := proxyUrl(service, params);
  result := JFetch(url, init).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow(service + ': HTTP ' + JStr(r.status));
      result := r;
    end);
end;

end.
