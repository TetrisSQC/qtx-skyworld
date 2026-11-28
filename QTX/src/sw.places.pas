unit sw.places;

// 1:1 port of NativeJS/src/places.js
// Places by name (cities, landmarks, addresses) and the name of a place, from
// OpenStreetMap's Nominatim (main.rs geocode / reverse). It sends CORS headers,
// so it is asked directly. Its usage policy: at most one request a second, no
// search-as-you-type, answers kept: so a search runs only on Enter or a click,
// requests wait their turn, and every answer is kept for the session.
// Data © OpenStreetMap contributors (ODbL).

interface

uses
  qtx.sysutils, sw.js;

// A Nominatim result as a place: {name, detail, lat, lon, kind, box: [south, north, west, east] | null}.
function placeOf(r: Variant): Variant;
// up to `limit` places matching a free-text query (a promise)
function searchPlaces(q: Variant; limit: Integer = 6): Variant;
// the name of the place at lat/lon (a town or district), or null (a promise)
function placeName(lat, lon: Float): Variant;

implementation

const
  BASE = 'https://nominatim.openstreetmap.org';
  GAP_MS = 1100;

var
  last: Float;
  queue: Variant;
  kept: Variant;

// fetch JSON from Nominatim, one request at a time, a second apart, answers kept
function ask(const url: String): Variant;
begin
  if not Truthy(kept) then kept := NewMap;
  if not Truthy(queue) then queue := Resolved(Undefined);
  if Truthy(kept.has(url)) then exit(kept.get(url));
  var p := queue.then(function (v: Variant): Variant
    begin
      var wait := last + GAP_MS - DateNow;
      var waited: Variant;
      if wait > 0 then
        waited := NewPromise(procedure (resolve, reject: Variant)
          begin
            SetTimeout(procedure begin CallFn(resolve); end, wait);
          end)
      else waited := Resolved(Undefined);
      result := waited.then(function (x: Variant): Variant
        begin
          last := DateNow;
          var init := NewObj;
          init.headers := NewObj;
          init.headers.Accept := 'application/json';
          result := JFetch(url, init);
        end).then(function (r: Variant): Variant
        begin
          if not Truthy(r.ok) then JSThrow('Ortssuche: HTTP ' + JStr(r.status));
          result := r.json();
        end);
    end);
  queue := p;
  // (a failed request is not kept: it may be asked again)
  p.catch(procedure (e: Variant) begin kept.delete(url); end);
  queue := p.catch(procedure (e: Variant) begin end);
  kept.set(url, p);
  result := p;
end;

function lang: String;
begin
  asm @result = ((typeof navigator !== 'undefined' && navigator.language) || 'de').slice(0, 2); end;
end;

function numOf(v: Variant): Float;
begin
  asm @result = Number(@v); end;
end;

function placeOf(r: Variant): Variant;
begin
  var lat := NaN; var lon := NaN;
  if not IsNullish(r) then
  begin
    lat := numOf(r.lat);
    lon := numOf(r.lon);
  end;
  if (not IsFiniteJS(lat)) or (not IsFiniteJS(lon)) then exit(JNull);
  var full := JStr(OrElse(r.display_name, ''));
  var name: Variant := OrElse(OrElse(r.name, Variant(full).split(',')[0]), '?');
  var detail: String;
  if Truthy(Variant(full).startsWith(name)) then
  begin
    var rest := Variant(full).slice(JStr(name).Length);
    asm @detail = (@rest).replace(/^,\s*/, ''); end;
  end else detail := full;
  var box: Variant := JNull;
  if IsArrayJS(r.boundingbox) then
  begin
    var b: Variant;
    var bb := r.boundingbox;
    asm @b = (@bb).map(Number); end;
    if Truthy(b.every(lambda (x: Variant): Boolean => IsFiniteJS(x))) then box := b;
  end;
  var kind := NewArr;
  if Truthy(r.&class) then kind.push(r.&class);
  if Truthy(r.&type) then kind.push(r.&type);
  result := NewObj;
  result.name := name;
  result.detail := detail;
  result.lat := lat;
  result.lon := lon;
  result.kind := kind.join('/');
  result.box := box;
end;

function searchPlaces(q: Variant; limit: Integer = 6): Variant;
begin
  var qs := JStr(OrElse(q, '')).Trim;
  if qs.Length < 2 then exit(Resolved(NewArr));
  var enc: String;
  asm @enc = encodeURIComponent(@qs); end;
  var url := BASE + '/search?format=jsonv2&limit=' + IntToStr(limit) + '&accept-language=' + lang + '&q=' + enc;
  result := ask(url).then(function (j: Variant): Variant
    begin
      var list: Variant := NewArr;
      if IsArrayJS(j) then list := j;
      result := NewArr;
      for var i := 0 to ArrLen(list) - 1 do
      begin
        var p := placeOf(list[i]);
        if Truthy(p) then result.push(p);
      end;
    end);
end;

function placeName(lat, lon: Float): Variant;
begin
  // (rounded: nearby clicks share one answer)
  var url := BASE + '/reverse?format=jsonv2&zoom=12&accept-language=' + lang + '&lat=' + Fixed(lat, 3) + '&lon=' + Fixed(lon, 3);
  result := ask(url).then(function (j: Variant): Variant
    begin
      if (not Truthy(j)) or Truthy(j.error) then exit(JNull);
      var a := OrElse(j.address, NewObj);
      var town := OrElse(OrElse(OrElse(OrElse(OrElse(a.city, a.town), a.village), a.municipality), a.county), j.name);
      var parts := NewArr;
      var cands := Arr([town, a.state, a.country]);
      for var i := 0 to 2 do
        if Truthy(cands[i]) and not Truthy(parts.includes(cands[i])) then parts.push(cands[i]);
      var s := JStr(parts.slice(0, 2).join(', '));
      if s = '' then result := JNull else result := s;
    end);
end;

end.
