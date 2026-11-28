unit sw.terrain.worker;

// 1:1 port of NativeJS/src/terrain/worker.js (worker role 'terrain', see sw.workers)
// Tile worker: fetches and decodes imagery and elevation, builds terrain
// meshes off the main thread (the Rust version's `Loader` worker pool), and
// answers the airfield questions (fieldsNear, field) and elevAt.
// Every async function of the original is a promise chain here, with the same
// order of side effects.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.workers, sw.mvt, sw.terrain.tilebuild, sw.terrain.nightlights,
  sw.airfield.geo, sw.airfield.level, sw.airfield.field;

procedure TerrainWorkerMain;

implementation

const
  VEC_CAP = 48;
  ELEV_CAP = 96;

var
  imageryUrl: String;
  runways: Variant;
  // NightLights, once the main thread gives its url
  lights: TNightLights;
  // levelled airfields (airfield/level terrainPatch)
  patches: Variant;
  aptUrl: Variant;
  aptDb: Variant;
  // vector tiles (water, land cover, airfields) for the tile mask; LRU of promises
  vecCache: Variant;
  // small LRU of decoded elevation tiles (promises, so concurrent jobs share a fetch)
  elevCache: Variant;
  // the raw samples ({h, n} or null), which the neighbours' clean-up looks into too
  rawCache: Variant;

function ELEV_URL(z, x, y: Integer): String;
begin
  result := 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/' + IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y) + '.png';
end;

function MASK_LAYERS: Variant; begin result := Arr(['water', 'landcover', 'aeroway', 'building']); end;

function asElev(v: Variant): TElevTile;
begin
  asm @result = @v; end;
end;

function asVar(o: TObject): Variant;
begin
  asm @result = @o; end;
end;

function vec(id: TTileId): Variant;
begin
  var k := id.key;
  var p := vecCache.get(k);
  if Truthy(p) then
  begin
    vecCache.delete(k);
    vecCache.set(k, p);
    exit(p);
  end;
  var tp := vecTemplate;
  p := tp.then(function (t: Variant): Variant
    begin
      var url := JStr(t).Replace('{z}', IntToStr(id.z)).Replace('{x}', IntToStr(id.x)).Replace('{y}', IntToStr(id.y));
      result := JFetch(url);
    end).then(function (res: Variant): Variant
    begin
      if (JNum(res.status) = 404) or (JNum(res.status) = 204) then exit(JNull);
      if not Truthy(res.ok) then JSThrow('vector ' + JStr(res.status));
      result := res.arrayBuffer().then(lambda (ab: Variant): Variant => maybeGunzip(U8(ab))).then(lambda (data: Variant): Variant => vector(decode(data, MASK_LAYERS)));
    end).catch(lambda (e: Variant): Variant => JNull);
  vecCache.set(k, p);
  while JNum(vecCache.size) > VEC_CAP do vecCache.delete(vecCache.keys().next().value);
  result := p;
end;

// an image's RGBA pixels: a promise of {w, h, data: Uint8Array}
function decodeImage(const url: String): Variant;
begin
  result := JFetch(url, O(['mode', 'cors'])).then(function (res: Variant): Variant
    begin
      if not Truthy(res.ok) then JSThrow(JStr(res.status) + ' ' + url);
      result := res.blob();
    end).then(function (blob: Variant): Variant
    begin
      asm @result = createImageBitmap(@blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' }); end;
    end).then(function (bmp: Variant): Variant
    begin
      asm
        var c = new OffscreenCanvas((@bmp).width, (@bmp).height);
        var g = c.getContext('2d', { willReadFrequently: true });
        g.drawImage(@bmp, 0, 0);
        var d = g.getImageData(0, 0, (@bmp).width, (@bmp).height).data;
        (@bmp).close();
        @result = { w: c.width, h: c.height, data: new Uint8Array(d.buffer) };
      end;
    end);
end;

type
  TMakeFn = function: Variant;

// LRU get-or-make on a Map of promises
function cached(map: Variant; cap: Integer; const k: String; make: TMakeFn): Variant;
begin
  var p := map.get(k);
  if Truthy(p) then
  begin
    map.delete(k);
    map.set(k, p);
    exit(p);
  end;
  p := make();
  map.set(k, p);
  while JNum(map.size) > cap do map.delete(map.keys().next().value);
  result := p;
end;

function rawElev(id: TTileId): Variant;
begin
  var n := Round(Pow(2, id.z));
  if (id.y < 0) or (id.y >= n) then exit(Resolved(JNull));
  var t := TTileId.Create(id.z, ((id.x mod n) + n) mod n, id.y);
  result := cached(rawCache, ELEV_CAP * 2, t.key, function: Variant
    begin
      result := decodeImage(ELEV_URL(t.z, t.x, t.y)).then(function (img: Variant): Variant
        begin
          result := O(['h', decodeRaw(img.data, Integer(img.w)), 'n', img.w]);
        end).catch(lambda (e: Variant): Variant => JNull);
    end);
end;

// the tile's elevation (a promise of a TElevTile in a Variant), despiked with its neighbours and on sea level, or null
function elev(id: TTileId): Variant;
begin
  result := cached(elevCache, ELEV_CAP, id.key, function: Variant
    begin
      var raws := NewArr;
      for var dy := -1 to 1 do
        for var dx := -1 to 1 do raws.push(rawElev(TTileId.Create(id.z, id.x + dx, id.y + dy)));
      // (its buildings come out of the data: tilebuild unbuild)
      var vp: Variant := JNull;
      if id.z = DATA_ZOOM then vp := vec(id).catch(lambda (e: Variant): Variant => JNull);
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
    end);
end;

function terrain(id: TTileId): Variant;
begin
  var anc := id.ancestor(DATA_ZOOM);
  var did := anc.tile; var ox := anc.ox; var oy := anc.oy; var sc := anc.scale;
  var url := imageryUrl.Replace('{z}', IntToStr(id.z)).Replace('{x}', IntToStr(id.x)).Replace('{y}', IntToStr(id.y));
  var mesh, maskV, maskMips, mips: Variant;
  var size := 0;
  var hasE := false;
  result := PromiseAll(Arr([elev(did), decodeImage(url).catch(lambda (e: Variant): Variant => JNull), vec(did)])).then(function (got: Variant): Variant
    begin
      var ev := got[0]; var img := got[1]; var vt := got[2];
      var e: TElevTile := nil;
      if Truthy(ev) then e := asElev(ev);
      hasE := Assigned(e);
      var ea: TElevAt := nil;
      if Assigned(e) then ea := lambda (u, v: Float): Float => e.sample(ox + u * sc, oy + v * sc);
      maskV := buildMask(vt, ox, oy, sc, id.widthM, ea);
      maskMips := mipChain(maskV, MASK);
      mesh := buildTileMesh(id, lambda (t: TTileId): TElevTile => e, runways, maskMips, patches);
      mips := JNull;
      if Truthy(img) and SameValue(img.w, img.h) and ((Integer(img.w) and (Integer(img.w) - 1)) = 0) then
      begin
        size := Integer(img.w);
        mips := mipChain(img.data, size);
      end;
      if Assigned(lights) then
        result := lights.tileMask(id, maskV, MASK).then(lambda (m: Variant): Variant => mipChain1(m, MASK)).catch(lambda (x: Variant): Variant => JNull)
      else result := JNull;
    end).then(function (lightMips: Variant): Variant
    begin
      // where in the data tile grid this tile sits (the shader's city light cells)
      var n := Round(Pow(2, Max(0, DATA_ZOOM - id.z)));
      var corner: Variant;
      var psc: Float;
      if id.z <= DATA_ZOOM then
      begin
        corner := Arr([id.x * n, id.y * n]);
        psc := n;
      end else
      begin
        corner := Arr([did.x, did.y]);
        psc := sc;
      end;
      var place := O(['z', id.z, 'corner', corner, 'ox', ox, 'oy', oy, 'sc', psc, 'spacing', id.widthM / 64]);
      result := ObjAssign(ObjAssign(NewObj, mesh), O(['mips', mips, 'size', size, 'hasElev', hasE, 'maskMips', maskMips, 'maskSize', MASK,
        'lightMips', lightMips, 'place', place]));
    end);
end;

// height (m) of the raw elevation data at lat/lon (radians), zoom DATA_ZOOM (a promise)
function elevAt(lat, lon: Float): Variant;
begin
  var t := TTileId.at(lat, lon, DATA_ZOOM);
  result := elev(t).then(function (ev: Variant): Variant
    begin
      if not Truthy(ev) then exit(JNull);
      var uv := t.frac(lat, lon);
      result := asElev(ev).sample(uv[0], uv[1]);
    end);
end;

// ---------------------------------------------------------------- airfields

function airportDb: Variant;
begin
  if Truthy(aptDb) then exit(Resolved(aptDb));
  var url: Variant := aptUrl;
  if not Truthy(url) then asm @url = new URL('airports.tsv.gz', self.location.href).href; end;
  result := JFetch(url).then(function (res: Variant): Variant
    begin
      if not Truthy(res.ok) then JSThrow('airports ' + JStr(res.status));
      result := res.arrayBuffer();
    end).then(function (ab: Variant): Variant
    begin
      var buf := U8(ab);
      if (Integer(buf[0]) = $1f) and (Integer(buf[1]) = $8b) then
        asm @result = new Response(new Blob([@buf]).stream().pipeThrough(new DecompressionStream('gzip'))).text(); end
      else
        asm @result = new TextDecoder().decode(@buf); end;
    end).then(function (text: Variant): Variant
    begin
      aptDb := parseDb(JStr(text));
      result := aptDb;
    end);
end;

// Build airfield idx: its Geo from the map and elevation tiles, levelled; the drawing data and the terrain patch.
function field(idx: Integer): Variant;
begin
  var db, apt: Variant;
  var ids: TTileIdArray;
  var dbp := airportDb;
  result := dbp.then(function (d: Variant): Variant
    begin
      db := d;
      apt := db.apts[idx];
      ids := geoTiles(apt);
      var vs := NewArr; var es := NewArr;
      for var id in ids do vs.push(vec(id));
      for var id in ids do es.push(elev(id));
      result := PromiseAll(Arr([PromiseAll(vs), PromiseAll(es)]));
    end).then(function (got: Variant): Variant
    begin
      var vts := got[0]; var els := got[1];
      var tiles := NewArr;
      for var i := 0 to ids.Length - 1 do tiles.push(O(['id', asVar(ids[i]), 'vt', vts[i]]));
      var em := NewMap;
      for var i := 0 to ids.Length - 1 do em.set(ids[i].key, els[i]);
      var elevFn: THeightFn := function (lat, lon: Float): Variant
        begin
          var t := TTileId.at(lat, lon, DATA_ZOOM);
          var ev := em.get(t.key);
          if not Truthy(ev) then exit(JNull);
          var uv := t.frac(lat, lon);
          result := asElev(ev).sample(uv[0], uv[1]);
        end;
      var g := buildGeo(db, idx, tiles, elevFn);
      g.level := levelGeo(g);
      var patch := terrainPatch(g, apt.ident);
      // the aircraft on the stands come from the traffic (airfield/traffic), which parks and moves them
      var f := buildField(g, O(['parked', 0]));
      var L := g.level;
      // what the traffic needs of the Geo on the main thread (structured clone)
      var lv: Variant := JNull;
      if Truthy(L) then lv := O(['lo', L.lo, 'step', L.step, 'nx', L.nx, 'ny', L.ny, 'F', L.F]);
      var geo := O([
        'idx', idx, 'ident', g.ident, 'kind', g.kind, 'origin', g.origin, 'e', g.e, 'n', g.n, 'u', g.u, 'center', g.center, 'elev', g.elev,
        'runways', g.runways, 'graph', g.graph, 'stands', g.stands,
        'hx', g.hx, 'hstep', g.hstep, 'hn', g.hn, 'hgrid', g.hgrid,
        'level', lv]);
      var rws := NewArr;
      for var i := 0 to ArrLen(g.runways) - 1 do
      begin
        var r := g.runways[i];
        rws.push(O(['ident', r.ident, 'len', r.len, 'width', r.width]));
      end;
      var res := O(['idx', idx, 'ident', apt.ident, 'name', apt.name, 'center', g.center, 'radius', JNum(g.radius) + 1500]);
      ObjAssign(res, f);
      res.patch := patch;
      res.geo := geo;
      res.runways := rws;
      result := res;
    end);
end;

function errText(err: Variant): String;
begin
  if Truthy(err) and Truthy(err.stack) then result := JStr(err.stack) else result := JStr(err);
end;

procedure TerrainWorkerMain;
begin
  imageryUrl := 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  runways := NewArr;
  lights := nil;
  patches := NewArr;
  aptUrl := JNull;
  aptDb := JNull;
  vecCache := NewMap;
  elevCache := NewMap;
  rawCache := NewMap;
  OnMainMessage(procedure (ev: Variant)
    begin
      var m := ev.data;
      var typ := JStr(m.&type);
      var fail := procedure (err: Variant)
        begin
          if typ = 'terrain' then PostToMain(O(['type', 'terrain', 'key', JStr(m.z) + '/' + JStr(m.x) + '/' + JStr(m.y), 'ok', false, 'error', JStr(err)]))
          else if typ = 'elevAt' then
          begin
            var hs := NewArr;
            for var i := 0 to ArrLen(m.points) - 1 do hs.push(JNull);
            PostToMain(O(['type', 'elevAt', 'req', m.req, 'heights', hs]));
          end
          else if (typ = 'field') or (typ = 'fieldsNear') then
            PostToMain(O(['type', typ, 'req', m.req, 'ok', false, 'error', errText(err), 'list', NewArr]));
        end;
      var failV: Variant;
      asm @failV = @fail; end;
      try
        if typ = 'config' then
        begin
          if Truthy(m.imagery) then imageryUrl := JStr(m.imagery);
          if Truthy(m.runways) then runways := m.runways;
          if Truthy(m.lights) and not Assigned(lights) then lights := TNightLights.Create(JStr(m.lights));
          if Truthy(m.airports) then aptUrl := m.airports;
          if Truthy(m.patch) then
          begin
            var keep := NewArr;
            for var i := 0 to ArrLen(patches) - 1 do if not SameValue(patches[i].key, m.patch.key) then keep.push(patches[i]);
            keep.push(m.patch);
            patches := keep;
          end;
          if Truthy(m.dropPatch) then
          begin
            var keep := NewArr;
            for var i := 0 to ArrLen(patches) - 1 do if not SameValue(patches[i].key, m.dropPatch) then keep.push(patches[i]);
            patches := keep;
          end;
          exit;
        end;
        if typ = 'terrain' then
        begin
          var id := TTileId.Create(Integer(m.z), Integer(m.x), Integer(m.y));
          terrain(id).then(procedure (t: Variant)
            begin
              var tr := Arr([t.verts.buffer, t.heights.buffer, t.water.buffer, t.sea.buffer]);
              var lists := Arr([OrElse(t.mips, NewArr), t.maskMips, OrElse(t.lightMips, NewArr)]);
              for var li := 0 to 2 do
                for var k := 0 to ArrLen(lists[li]) - 1 do tr.push(lists[li][k].buffer);
              PostToMain(O(['type', 'terrain', 'key', id.key, 'ok', true, 'tile', t]), tr);
            end, failV);
          exit;
        end;
        if typ = 'fieldsNear' then
        begin
          var dbp := airportDb;
          dbp.then(procedure (db: Variant)
            begin
              var all := near(db, JNum(m.lat), JNum(m.lon), JNum(m.radius)).slice(0, 6);
              var list := NewArr;
              for var i := 0 to ArrLen(all) - 1 do
              begin
                var idx := all[i][0]; var a := db.apts[idx];
                list.push(O(['idx', idx, 'd', all[i][1], 'ident', a.ident, 'reach', reach(a), 'paved', ArrLen(a.rwys) > 0]));
              end;
              PostToMain(O(['type', 'fieldsNear', 'req', m.req, 'list', list]));
            end, failV);
          exit;
        end;
        if typ = 'field' then
        begin
          field(Integer(m.idx)).then(procedure (f: Variant)
            begin
              var tr := Arr([f.verts.buffer, f.idx.buffer, f.lights.buffer, f.props.buffer]);
              if Truthy(f.patch) then
              begin
                tr.push(f.patch.T.buffer);
                tr.push(f.patch.W.buffer);
              end;
              PostToMain(O(['type', 'field', 'req', m.req, 'ok', true, 'field', f]), tr);
            end, failV);
          exit;
        end;
        if typ = 'elevAt' then
        begin
          var ps := NewArr;
          for var i := 0 to ArrLen(m.points) - 1 do ps.push(elevAt(JNum(m.points[i][0]), JNum(m.points[i][1])));
          PromiseAll(ps).then(procedure (hs: Variant)
            begin
              PostToMain(O(['type', 'elevAt', 'req', m.req, 'heights', hs]));
            end, failV);
        end;
      except
        on e: Exception do fail(e.Message);
      end;
    end);
end;

end.
