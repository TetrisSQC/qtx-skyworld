unit sw.snow_worker;

// 1:1 port of NativeJS/src/snow_worker.js (worker role 'snow', see sw.workers)
// The snow cover's worker (snowmap.rs run/build): finds the newest IMS
// analysis (through proxy.php), reads it as it streams in (some 38 MB of
// digits, kept as two bits a cell), looks again every half hour, and draws
// the map round a point when asked. Messages in: {at: [x, y, z]} (a point on
// the sea-level sphere), base (the page's folder URL). Out: {map: Uint8Array, at, y, d} or {error}.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.workers, sw.proxy, sw.snowmap;

procedure SnowWorkerMain;

implementation

const
  // the newest file is looked for this many days back (tomorrow's 00 UTC analysis is out from about 14 UTC today)
  DAYS_BACK = 6;
  LOOK_AGAIN_MS = 30 * 60000;

var
  grid: Variant;     // {bits, y, d} or null
  looked: Float;
  loading: Variant;  // a promise of the grid, or null
  base: String;

// one day's analysis, read as it streams in: a promise of {bits, y, d} or null
function readDay(y, d: Integer): Variant;
begin
  var q := NewObj;
  q.y := IntToStr(y);
  q.d := IntToStr(d);
  var url: Variant;
  var rel := proxyUrl('snow', q);
  var bs := base;
  asm @url = new URL(@rel, @bs); end;
  result := JFetch(url).then(function (r: Variant): Variant
    begin
      if (not Truthy(r.ok)) or not Truthy(r.body) then exit(JNull);
      var g := TGridReader.Create;
      var reader: Variant;
      asm @reader = (@r).body.pipeThrough(new DecompressionStream('gzip')).getReader(); end;
      var pump: function: Variant;
      pump := function: Variant
        begin
          result := reader.read().then(function (chunk: Variant): Variant
            begin
              if Truthy(chunk.done) then
              begin
                if g.finish then
                begin
                  result := NewObj;
                  result.bits := g.bits; result.y := y; result.d := d;
                end else result := JNull;
                exit;
              end;
              g.feed(chunk.value);
              result := pump();
            end);
        end;
      result := pump();
    end);
end;

function newest: Variant;
begin
  if Truthy(grid) and (DateNow - looked < LOOK_AGAIN_MS) then exit(Resolved(grid));
  looked := DateNow;
  var tryAgo: function (ago: Integer): Variant;
  tryAgo := function (ago: Integer): Variant
    begin
      if ago > DAYS_BACK then
      begin
        if not Truthy(grid) then JSThrow('keine Schneeanalyse erreichbar');
        exit(Resolved(grid));
      end;
      var ud := utcDay(DateNow, ago);
      var y := Integer(ud.y); var d := Integer(ud.d);
      if Truthy(grid) and SameValue(grid.y, y) and SameValue(grid.d, d) then exit(Resolved(grid));
      result := readDay(y, d).then(function (g: Variant): Variant
        begin
          if Truthy(g) then
          begin
            grid := g;
            result := g;
          end else result := tryAgo(ago + 1);
        end, function (e: Variant): Variant
        begin
          // (not out yet, or unreadable: the day before)
          result := tryAgo(ago + 1);
        end);
    end;
  result := tryAgo(-1);
end;

procedure SnowWorkerMain;
begin
  grid := JNull;
  looked := 0;
  loading := JNull;
  asm @base = self.location.href; end;
  OnMainMessage(procedure (m: Variant)
    begin
      var at := m.data.at;
      if Truthy(m.data.base) then base := JStr(m.data.base);
      if not Truthy(loading) then
        loading := newest().finally(procedure begin loading := JNull; end);
      loading.then(procedure (g: Variant)
        begin
          var map := buildMap(g.bits, TVec(at));
          var msg := NewObj;
          msg.map := map; msg.at := at; msg.y := g.y; msg.d := g.d;
          PostToMain(msg, Arr([map.buffer]));
        end, procedure (e: Variant)
        begin
          var msg := NewObj;
          if Truthy(e) and Truthy(e.message) then msg.error := JStr(e.message) else msg.error := JStr(e);
          PostToMain(msg);
        end);
    end);
end;

end.
