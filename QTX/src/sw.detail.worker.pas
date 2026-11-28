unit sw.detail.worker;

// 1:1 port of NativeJS/src/detail/worker.js (worker role 'detail', see sw.workers)
// Detail worker: fetches a tile's vector data (OpenFreeMap), elevation
// (Terrarium, as the terrain worker) and satellite image (its four children one
// zoom down, as buildings.rs `load_atlas`), and builds its buildings and trees
// off the main thread. The async functions are promise chains.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.workers, sw.mvt, sw.terrain.tilebuild, sw.detail.buildings,
  sw.detail.roads, sw.detail.build;

procedure DetailWorkerMain;

implementation

var
  imageryUrl: String;
  // raw elevation samples ({h, n} or null) by tile key, a few kept for the neighbours' clean-up
  rawCache: Variant;

function ELEV_URL(z, x, y: Integer): String;
begin
  result := 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/' + IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y) + '.png';
end;

function asVar(o: TObject): Variant;
begin
  asm @result = @o; end;
end;

function asElev(v: Variant): TElevTile;
begin
  asm @result = @v || null; end;
end;

function bitmap(const url: String): Variant;
begin
  result := JFetch(url, O(['mode', 'cors'])).then(function (res: Variant): Variant
    begin
      if not Truthy(res.ok) then JSThrow(JStr(res.status) + ' ' + url);
      result := res.blob();
    end).then(function (blob: Variant): Variant
    begin
      asm @result = createImageBitmap(@blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' }); end;
    end);
end;

function rawElev(id: TTileId): Variant;
begin
  var n := 1 shl id.z;
  if (id.y < 0) or (id.y >= n) then exit(Resolved(JNull));
  var t := TTileId.Create(id.z, ((id.x mod n) + n) mod n, id.y);
  var k := t.key;
  var p := rawCache.get(k);
  if Truthy(p) then
  begin
    rawCache.delete(k);
    rawCache.set(k, p);
    exit(p);
  end;
  p := bitmap(ELEV_URL(t.z, t.x, t.y)).then(function (bmp: Variant): Variant
    begin
      var d, w: Variant;
      asm
        const c = new OffscreenCanvas((@bmp).width, (@bmp).height);
        const g = c.getContext('2d', { willReadFrequently: true });
        g.drawImage(@bmp, 0, 0);
        @d = new Uint8Array(g.getImageData(0, 0, (@bmp).width, (@bmp).height).data.buffer);
        (@bmp).close();
        @w = c.width;
      end;
      result := O(['h', decodeRaw(d, Integer(w)), 'n', w]);
    end).catch(lambda (e: Variant): Variant => JNull);
  rawCache.set(k, p);
  while JNum(rawCache.size) > 48 do rawCache.delete(rawCache.keys().next().value);
  result := p;
end;

// the tile's elevation (a promise of a TElevTile in a Variant), despiked with its neighbours and on sea level, or null
function elev(id: TTileId): Variant;
begin
  var raws := NewArr;
  for var dy := -1 to 1 do
    for var dx := -1 to 1 do raws.push(rawElev(TTileId.Create(id.z, id.x + dx, id.y + dy)));
  // (its buildings come out of the data, as for the terrain: tilebuild unbuild)
  var vp := fetchVector(id.z, id.x, id.y).catch(lambda (e: Variant): Variant => JNull);
  result := PromiseAll(Arr([PromiseAll(raws), vp])).then(function (both: Variant): Variant
    begin
      var all := both[0]; var vt := both[1];
      var c := all[4];
      if not Truthy(c) then exit(JNull);
      var near: TNearFn := function (dx, dy: Integer): Variant
        begin
          var t := all[(dy + 1) * 3 + dx + 1];
          if Truthy(t) and SameValue(t.n, c.n) then result := t.h else result := JNull;
        end;
      result := asVar(cleanElev(id, c.h.slice(), Integer(c.n), near, vt));
    end);
end;

function atlasOf(id: TTileId): Variant;
begin
  var kids := id.children;
  var ps := NewArr;
  for var k in kids do
    ps.push(bitmap(imageryUrl.Replace('{z}', IntToStr(k.z)).Replace('{x}', IntToStr(k.x)).Replace('{y}', IntToStr(k.y))).catch(lambda (e: Variant): Variant => JNull));
  result := PromiseAll(ps).then(function (bmps: Variant): Variant
    begin
      var any := false;
      for var i := 0 to ArrLen(bmps) - 1 do if Truthy(bmps[i]) then any := true;
      if not any then exit(JNull);
      var A := ATLAS;
      asm
        const c = new OffscreenCanvas(@A, @A);
        const g = c.getContext('2d', { willReadFrequently: true });
        g.fillStyle = 'rgb(110,110,110)';
        g.fillRect(0, 0, @A, @A);
        const h = (@A) / 2;
        (@bmps).forEach((b, k) => {
          if (!b) return;
          g.drawImage(b, (k % 2) * h, Math.floor(k / 2) * h, h, h);
          b.close();
        });
        @result = new Uint8Array(g.getImageData(0, 0, @A, @A).data.buffer);
      end;
    end);
end;

function neighbour(&out: Variant; const k: String; tv: Variant): Variant; forward;

// Neighbouring tiles a bridge of this tile runs into (sw.detail.roads follows it there to where it lands).
function neighbours(id: TTileId; vt: Variant): Variant;
begin
  var ext := JNum(vt.extent); var n := 1 shl id.z;
  var want := NewMap;
  for var i := 0 to ArrLen(vt.roads) - 1 do
  begin
    var r := vt.roads[i];
    var cls := Round(JNum(r.cls));
    if (JNum(r.brunnel) <> 1) or (cls > RC_RAIL) or (cls = RC_PATH) then continue;
    for var pc in clip(ringOf(r.pts), ext) do
      for var p in [pc[0], pc[pc.Length - 1]] do
      begin
        var dx := 0;
        if p[0] <= 0.01 then dx := -1 else if p[0] >= ext - 0.01 then dx := 1;
        var dy := 0;
        if dx = 0 then
        begin
          if p[1] <= 0.01 then dy := -1 else if p[1] >= ext - 0.01 then dy := 1;
        end;
        if (dx = 0) and (dy = 0) then continue;
        var x := (((id.x + dx) mod n) + n) mod n; var y := id.y + dy;
        if (y >= 0) and (y < n) then want.set(IntToStr(id.z) + '/' + IntToStr(x) + '/' + IntToStr(y), asVar(TTileId.Create(id.z, x, y)));
      end;
  end;
  if JNum(want.size) = 0 then exit(Resolved(JNull));
  var &out := NewMap;
  var jobs := NewArr;
  var keys: Variant;
  asm @keys = [...(@want).keys()]; end;
  for var i := 0 to ArrLen(keys) - 1 do jobs.push(neighbour(&out, JStr(keys[i]), want.get(keys[i])));
  result := PromiseAll(jobs).then(lambda (x: Variant): Variant => &out);
end;

function neighbour(&out: Variant; const k: String; tv: Variant): Variant;
begin
  var t: TTileId;
  asm @t = @tv; end;
  result := PromiseAll(Arr([fetchVector(t.z, t.x, t.y), elev(t)])).then(function (both: Variant): Variant
    begin
      &out.set(k, O(['vt', both[0], 'elev', both[1]]));
      result := JNull;
    end).catch(lambda (e: Variant): Variant => JNull); // (the bridge lands at the border instead)
end;

function errText(err: Variant): String;
begin
  if Truthy(err) and Truthy(err.stack) then result := JStr(err.stack) else result := JStr(err);
end;

procedure DetailWorkerMain;
begin
  imageryUrl := 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  rawCache := NewMap;
  OnMainMessage(procedure (ev: Variant)
    begin
      var m := ev.data;
      var typ := JStr(m.&type);
      if typ = 'config' then
      begin
        if Truthy(m.imagery) then imageryUrl := JStr(m.imagery);
        exit;
      end;
      if typ <> 'detail' then exit;
      var id := TTileId.Create(Integer(m.z), Integer(m.x), Integer(m.y));
      var fail := procedure (err: Variant)
        begin
          PostToMain(O(['type', 'detail', 'key', m.key, 'gen', m.gen, 'ok', false, 'error', errText(err)]));
        end;
      var failV: Variant;
      asm @failV = @fail; end;
      var opts: Variant;
      asm @opts = { ...((@m).opts || {}) }; end;
      PromiseAll(Arr([fetchVector(id.z, id.x, id.y), elev(id), atlasOf(id)])).then(function (all: Variant): Variant
        begin
          var vt := all[0];
          var nb: Variant := Resolved(JNull);
          if not SameValue(opts.roads, false) then nb := neighbours(id, vt);
          result := nb.then(function (nbr: Variant): Variant
            begin
              if not SameValue(opts.roads, false) then opts.nbr := nbr;
              var t0 := PerfNow;
              var d := buildDetail(id, vt, asElev(all[1]), all[2], opts);
              d.ms := PerfNow - t0;
              PostToMain(O(['type', 'detail', 'key', m.key, 'gen', m.gen, 'ok', true, 'data', d]), transferables(d));
              result := JNull;
            end);
        end).catch(failV);
    end);
end;

end.
