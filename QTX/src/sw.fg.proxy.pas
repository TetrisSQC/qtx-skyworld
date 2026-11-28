unit sw.fg.proxy;

// 1:1 port of NativeJS/src/fg/proxy.js
// FlightGear's aircraft mirrors send no CORS headers, so the browser reads them
// through a small same-origin proxy: `fgproxy.php` on the web server
// (public/fgproxy.php), and the same thing as a Vite middleware under
// `npm run dev`. Both take `?url=<mirror URL>` and pass Range requests
// through, so a package's zip can be read in pieces.
//
// Only FlightGear's own files are let through (the 2020 aircraft collection
// on the mirrors its catalogue names); public/fgproxy.php repeats these rules.

interface

uses
  qtx.sysutils, sw.js;

const
  CATALOG = 'https://mirrors.ibiblio.org/flightgear/ftp/Aircraft-2020/catalog.xml';

// host -> path prefix of the 2020 aircraft collection on it
function MIRRORS: Variant;
// The HTTPS URL the proxy may fetch for `url`, or null if it is not one of the collection's files.
function fgAllowed(url: Variant): Variant;
// The proxy's URL for a mirror file (relative to the page, like the app's other files).
function fgProxyUrl(url: Variant; base: String = './fgproxy.php'): String;
// `fetch` for a mirror file, through the proxy.
function fgFetch(url, init: Variant): Variant;
// Bytes [start, end) of a mirror file; null if the mirror ignored the range (a promise).
function fgRange(url: Variant; start, stop: Float): Variant;

implementation

var FMIRRORS: Variant;

function MIRRORS: Variant;
begin
  if not Truthy(FMIRRORS) then
    FMIRRORS := O(['mirrors.ibiblio.org', '/flightgear/ftp/Aircraft-2020/', 'de1mirror.flightgear.org', '/fgaddon/Aircraft-2020/',
      'us1mirror.flightgear.org', '/fgaddon/Aircraft-2020/', 'terrasync.eti.pg.gda.pl', '/fgaddon/Aircraft-2020/']);
  result := FMIRRORS;
end;

function fgAllowed(url: Variant): Variant;
begin
  var mirrors := MIRRORS;
  asm
    {
    @result = null;
    const uu = @url;
    if (typeof uu === 'string' && !uu.includes('%')) { // (the names of the collection need no escapes)
      let u = null;
      try {
        u = new URL(uu);
      } catch (e) {
        u = null;
      }
      if (u && (u.protocol === 'https:' || u.protocol === 'http:') && !(u.username || u.password || u.port || u.search || u.hash)) {
        const prefix = (@mirrors)[u.hostname];
        if (prefix) {
          const path = u.pathname.replace(/\/{2,}/g, '/');
          if (path.startsWith(prefix) && !path.includes('/../') && !path.includes('/./') && /\.(xml|zip|png|jpe?g)$/i.test(path)) @result = 'https://' + u.hostname + path;
        }
      }
    }
    }
  end;
end;

function fgProxyUrl(url: Variant; base: String = './fgproxy.php'): String;
begin
  var ok := fgAllowed(url);
  if not Truthy(ok) then JSThrow('not a FlightGear mirror file: ' + JStr(url));
  asm @result = (@base) + '?url=' + encodeURIComponent(@ok); end;
end;

function fgFetch(url, init: Variant): Variant;
begin
  result := JFetch(fgProxyUrl(url), init);
end;

function fgRange(url: Variant; start, stop: Float): Variant;
begin
  var range := 'bytes=' + JStr(start) + '-' + JStr(stop - 1);
  result := fgFetch(url, O(['headers', O(['Range', range])])).then(function (res: Variant): Variant
    begin
      if JNum(res.status) <> 206 then exit(JNull);
      result := res.arrayBuffer().then(lambda (ab: Variant): Variant => U8(ab));
    end);
end;

end.
