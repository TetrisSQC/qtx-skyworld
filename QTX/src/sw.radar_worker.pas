unit sw.radar_worker;

// 1:1 port of NativeJS/src/radar_worker.js (worker role 'radar', see sw.workers)
// The weather radar's worker (livewx.rs spawn_radar): RainViewer's newest
// picture round a point, its 3x3 zoom-6 tiles and coverage tiles decoded
// and analysed (sw.radar), off the main thread. Asked with {lat, lon}; answers
// {radar: {cells, deck, cover, here, time}} or {error}. The tiles of the picture in
// use and the coverage tiles (which hardly change) are kept.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.workers, sw.radar;

procedure RadarWorkerMain;

implementation

const
  MAPS = 'https://api.rainviewer.com/public/weather-maps.json';
  // a newer picture is looked for after this long (s; RainViewer makes one every ten minutes)
  REFRESH = 300;
  // a picture older than this is no longer the weather now (s)
  STALE = 2700;

var
  frame: Variant;   // {host, path, time, at (ms)} or null
  tiles: Variant;   // "x/y" -> Float32Array dBZ (of frame.path)
  covers: Variant;  // "x/y" -> Uint8Array
  canvas, ctx: Variant;

function newestFrame: Variant;
begin
  if Truthy(frame) and (DateNow - JNum(frame.at) < REFRESH * 1000) then exit(Resolved(frame));
  result := JFetch(MAPS).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow('RainViewer: HTTP ' + JStr(r.status));
      result := r.json();
    end).then(function (j: Variant): Variant
    begin
      var past: Variant := Undefined;
      if (not IsNullish(j)) and not IsNullish(j.radar) then past := j.radar.past;
      var last: Variant := JNull;
      if IsArrayJS(past) and (ArrLen(past) > 0) then last := past[ArrLen(past) - 1];
      if IsNullish(last) or (not Truthy(last.path)) or (JTypeOf(last.time) <> 'number') then JSThrow('RainViewer: kein Radarbild');
      if (not Truthy(frame)) or not SameValue(frame.path, last.path) then tiles.clear();
      var f := NewObj;
      f.host := OrElse(j.host, 'https://tilecache.rainviewer.com');
      f.path := last.path;
      f.time := last.time;
      f.at := DateNow;
      frame := f;
      result := f;
    end);
end;

// a 256x256 PNG's RGBA bytes, exactly as stored (no premultiplying, no colour management)
function pixels(const url: String): Variant;
begin
  result := JFetch(url).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow('Radarkachel: HTTP ' + JStr(r.status));
      result := r.blob();
    end).then(function (b: Variant): Variant
    begin
      asm @result = createImageBitmap(@b, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' }); end;
    end).then(function (bmp: Variant): Variant
    begin
      if (JNum(bmp.width) <> 256) or (JNum(bmp.height) <> 256) then JSThrow('Radarkachel ' + JStr(bmp.width) + 'x' + JStr(bmp.height));
      if not Truthy(canvas) then
      begin
        asm @canvas = new OffscreenCanvas(256, 256); end;
        var o := NewObj;
        o.willReadFrequently := true;
        ctx := canvas.getContext('2d', o);
      end;
      ctx.clearRect(0, 0, 256, 256);
      ctx.drawImage(bmp, 0, 0);
      bmp.close();
      result := ctx.getImageData(0, 0, 256, 256).data;
    end);
end;

// one tile of the block: its picture and coverage (kept), copied into the echo at (tx, ty)
function tileJob(e: TEcho; f: Variant; s, z, x, y, tx, ty: Integer): Variant;
begin
  var key := IntToStr(x) + '/' + IntToStr(y);
  var host := JStr(f.host); var path := JStr(f.path);
  // (smooth 0: the pixels as measured; snow 0: one palette)
  var tileUrl := host + path + '/256/' + IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y) + '/2/0_0.png';
  var covUrl := host + '/v2/coverage/0/256/' + IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y) + '/0/0_0.png';
  var tileP: Variant;
  if Truthy(tiles.has(key)) then tileP := Resolved(JNull)
  else tileP := pixels(tileUrl).then(function (px: Variant): Variant begin tiles.set(key, decodeTile(px)); result := JNull; end);
  result := tileP.then(function (v: Variant): Variant
    begin
      if Truthy(covers.has(key)) then result := JNull
      else result := pixels(covUrl).then(function (px: Variant): Variant begin covers.set(key, decodeCover(px)); result := JNull; end);
    end).then(function (v: Variant): Variant
    begin
      var d := tiles.get(key); var c := covers.get(key);
      for var j := 0 to 255 do
      begin
        var row := (ty * 256 + j) * s + tx * 256;
        e.dbz.set(d.subarray(j * 256, j * 256 + 256), row);
        e.cover.set(c.subarray(j * 256, j * 256 + 256), row);
      end;
      result := JNull;
    end);
end;

function echoAt(f: Variant; lat, lon: Float): Variant;
begin
  var bl := TEcho.block(lat, lon);
  var z := bl[0]; var tx0 := bl[1]; var ty0 := bl[2]; var n := bl[3];
  var s := 256 * n;
  var dbz := F32(s * s);
  dbz.fill(NaN);
  var e := TEcho.Create(z, tx0 * 256, ty0 * 256, s, s, dbz, U8(s * s));
  var wrap := Round(Pow(2, z));
  var jobs := NewArr;
  for var ty := 0 to n - 1 do
    for var tx := 0 to n - 1 do
      jobs.push(tileJob(e, f, s, z, ((tx0 + tx) mod wrap + wrap) mod wrap, ty0 + ty, tx, ty));
  var ev: Variant;
  asm @ev = @e; end;
  result := PromiseAll(jobs).then(lambda (v: Variant): Variant => ev);
end;

function asEcho(v: Variant): TEcho;
begin
  asm @result = @v; end;
end;

procedure RadarWorkerMain;
begin
  frame := JNull;
  tiles := NewMap;
  covers := NewMap;
  OnMainMessage(procedure (m: Variant)
    begin
      var lat := JNum(m.data.lat); var lon := JNum(m.data.lon);
      var fr: Variant;
      newestFrame().then(function (f: Variant): Variant
        begin
          if DateNow / 1000 - JNum(f.time) > STALE then JSThrow('das Radarbild ist alt');
          fr := f;
          result := echoAt(f, lat, lon);
        end).then(procedure (ev: Variant)
        begin
          var r := analyse(asEcho(ev), [lat, lon]);
          var radar := ObjAssign(NewObj, r);
          radar.time := fr.time;
          var msg := NewObj;
          msg.radar := radar;
          PostToMain(msg);
        end).catch(procedure (err: Variant)
        begin
          var msg := NewObj;
          if Truthy(err) and Truthy(err.message) then msg.error := JStr(err.message) else msg.error := JStr(err);
          PostToMain(msg);
        end);
    end);
end;

end.
