unit sw.terrain.nightlights;

// 1:1 port of NativeJS/src/terrain/nightlights.js
// Artificial light at night (port of sources.rs `NightLights`): NASA's Black
// Marble 2016 (public domain, NASA Earth Observatory), packed by
// assets/mknight.py into public/night_lights.bin: 15" grayscale in 1-degree
// blocks (zlib each), plus two coarser levels for tiles seen from far away.
// The file is 27 MB, so only its header, the block offsets and the blocks a
// tile needs are fetched (HTTP range requests; a server that ignores Range
// hands over the whole file once, which works too).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo;

type
  TNightLights = class
  public
    url: String;
    // fetchFn(url, init) like fetch (a JS function)
    fetchFn: Variant;
    // a promise, or null
    ready: Variant;
    // the file, if the server sent it all (a Uint8Array), or null
    whole: Variant;
    // block index -> Promise<Uint8Array | null>
    cache: Variant;
    b: Integer;
    // [cols, rows, deg, first] per level
    levels: array of TIntArray;
    offs: Variant;
    base: Integer;
    constructor Create(aurl: String); overload;
    constructor Create(aurl: String; afetch: Variant); overload;
    // bytes a..z of the file (a promise of a Uint8Array)
    function range(a, z: Integer): Variant;
    // the header and the block offsets (a promise)
    function init: Variant;
    // block i unpacked (b*b bytes) or null where it is dark (a promise)
    function block(i: Integer): Variant;
    // One byte per mask pixel (maskN x maskN; JS `MASK`) of tile id (a promise of a Uint8Array):
    // 0..255 = 0..1 linear, averaged over the pixel; nothing over water (`mask`: the RGBA tile mask, R = water; may be null).
    function tileMask(id: TTileId; mask: Variant; maskN: Integer = 256): Variant;
    // The light rising off the ground on an n x n grid of `cell`-metre cells
    // centred on (lat0, lon0) degrees, north row first (sources.rs grid, for
    // sw.skyglow): each cell the mean of a few taps of the finest level. Promise of a Float32Array.
    function grid(lat0, lon0: Float; n: Integer; cell: Float): Variant;
  end;

// Box-filtered mip chain of a square one-byte image (size a power of two).
function mipChain1(data: Variant; size: Integer): Variant;

implementation

const
  // blocks kept unpacked per reader (57.6 KB each)
  CACHE_N = 160;

// Light of a saturated map pixel (1 = the terrain shader's brightest downtown).
function NL_PEAK: Float; begin result := 0.5; end;
// Exponent from the map's grey to linear light.
function NL_CURVE: Float; begin result := 4.4; end;

var
  gLin: Variant;

function LIN: Variant;
begin
  if not Truthy(gLin) then
  begin
    gLin := F32(256);
    for var v := 0 to 255 do gLin[v] := NL_PEAK * Pow(v / 255, NL_CURVE);
  end;
  result := gLin;
end;

// zlib-wrapped deflate, unpacked (a promise of a Uint8Array)
function inflate(bytes: Variant): Variant;
begin
  asm
    var ds = new DecompressionStream('deflate');
    @result = new Response(new Blob([@bytes]).stream().pipeThrough(ds)).arrayBuffer().then(function (b) { return new Uint8Array(b); });
  end;
end;

// little-endian u16 at i
function u16le(bb: Variant; i: Integer): Integer;
begin
  result := Integer(bb[i]) or (Integer(bb[i + 1]) shl 8);
end;

{ TNightLights }

constructor TNightLights.Create(aurl: String);
var f: Variant;
begin
  asm @f = function (u, init) { return fetch(u, init); }; end;
  Create(aurl, f);
end;

constructor TNightLights.Create(aurl: String; afetch: Variant);
begin
  url := aurl;
  fetchFn := afetch;
  ready := JNull;
  whole := JNull;
  cache := NewMap;
end;

function TNightLights.range(a, z: Integer): Variant;
begin
  if Truthy(whole) then exit(Resolved(whole.subarray(a, z)));
  var me := Self;
  var init := O(['headers', O(['Range', 'bytes=' + IntToStr(a) + '-' + IntToStr(z - 1)])]);
  var res: Variant;
  result := CallFn(fetchFn, url, init).then(function (r: Variant): Variant
    begin
      if not Truthy(r.ok) then JSThrow('night lights ' + JStr(r.status));
      res := r;
      result := r.arrayBuffer();
    end).then(function (ab: Variant): Variant
    begin
      var buf := U8(ab);
      if JNum(res.status) = 206 then exit(buf);
      me.whole := buf;
      result := buf.subarray(a, z);
    end);
end;

function TNightLights.init: Variant;
begin
  if not Truthy(ready) then
  begin
    var me := Self;
    var o, first: Integer;
    var p := range(0, 64).then(function (h: Variant): Variant
      begin
        var magic: String;
        asm @magic = String.fromCharCode((@h)[0], (@h)[1], (@h)[2], (@h)[3]); end;
        if magic <> 'NLM2' then JSThrow('night_lights.bin: bad magic');
        me.b := u16le(h, 4);
        var n := Integer(h[6]);
        me.levels := [];
        first := 0;
        for var l := 0 to n - 1 do
        begin
          var c := u16le(h, 7 + l * 6); var r := u16le(h, 9 + l * 6); var d := u16le(h, 11 + l * 6);
          me.levels.Add([c, r, d, first]);
          first := first + c * r;
        end;
        o := 7 + n * 6;
        result := me.range(o, o + (first + 1) * 4);
      end).then(function (ob: Variant): Variant
      begin
        me.offs := U32(first + 1);
        var dv: Variant;
        asm @dv = new DataView((@ob).buffer, (@ob).byteOffset, (@ob).byteLength); end;
        for var i := 0 to first do me.offs[i] := dv.getUint32(i * 4, true);
        me.base := o + (first + 1) * 4;
        result := JNull;
      end);
    ready := p.catch(function (e: Variant): Variant
      begin
        me.ready := JNull;
        JSRethrow(e);
      end);
  end;
  result := ready;
end;

function TNightLights.block(i: Integer): Variant;
begin
  var p := cache.get(i);
  if Truthy(p) then
  begin
    cache.delete(i);
    cache.set(i, p);
    exit(p);
  end;
  var a := Integer(offs[i]); var z := Integer(offs[i + 1]);
  var me := Self;
  if a = z then p := Resolved(JNull)
  else
    p := range(base + a, base + z).then(lambda (bytes: Variant): Variant => inflate(bytes)).then(function (px: Variant): Variant
      begin
        if ArrLen(px) >= me.b * me.b then exit(px);
        var &out := U8(me.b * me.b);
        &out.set(px);
        result := &out;
      end).catch(lambda (e: Variant): Variant => JNull);
  cache.set(i, p);
  while JNum(cache.size) > CACHE_N do cache.delete(cache.keys().next().value);
  result := p;
end;

function TNightLights.tileMask(id: TTileId; mask: Variant; maskN: Integer = 256): Variant;
begin
  var me := Self;
  var ip := init;
  result := ip.then(function (x: Variant): Variant
    begin
      var tileDeg := 360 / Pow(2, id.z);
      var pxOf := function (l: Integer): Float
        begin
          result := (me.b / me.levels[l][2]) * tileDeg / maskN;
        end;
      var lv := -1;
      for var l := 0 to me.levels.Length - 1 do
        if pxOf(l) <= 1.5 then
        begin
          lv := l;
          break;
        end;
      if lv < 0 then lv := me.levels.Length - 1;
      var cols := me.levels[lv][0]; var rows := me.levels[lv][1]; var deg := me.levels[lv][2]; var first := me.levels[lv][3];
      var ppd := me.b / deg;
      var taps := Max(1, Min(4, Ceil(pxOf(lv))));
      var n := maskN * taps;
      var D := 180 / PI;
      var xs0: TIntArray := []; var xsf: TFloatArray := [];
      var ys0: TIntArray := []; var ysf: TFloatArray := [];
      for var k := 0 to n - 1 do
      begin
        var g := (id.latLon((k + 0.5) / n, 0.5)[1] * D + 180) * ppd - 0.5;
        xs0.Add(Floor(g));
        xsf.Add(g - Floor(g));
      end;
      for var k := 0 to n - 1 do
      begin
        var g := (90 - id.latLon(0.5, (k + 0.5) / n)[0] * D) * ppd - 0.5;
        ys0.Add(Floor(g));
        ysf.Add(g - Floor(g));
      end;
      var bb := me.b;
      var W := cols * bb; var Hh := rows * bb;
      var wrapX := lambda (xx: Integer): Integer => ((xx mod W) + W) mod W;
      var clampY := lambda (yy: Integer): Integer => Max(0, Min(Hh - 1, yy));
      // the blocks this tile touches
      var bxs := NewSet; var bys := NewSet;
      for var x0 in xs0 do
      begin
        bxs.add(wrapX(x0) div bb);
        bxs.add(wrapX(x0 + 1) div bb);
      end;
      for var y0 in ys0 do
      begin
        bys.add(clampY(y0) div bb);
        bys.add(clampY(y0 + 1) div bb);
      end;
      var keys := NewArr;
      var byl, bxl: Variant;
      asm @byl = [...@bys]; @bxl = [...@bxs]; end;
      for var i := 0 to ArrLen(byl) - 1 do
        for var j := 0 to ArrLen(bxl) - 1 do keys.push(first + Integer(byl[i]) * cols + Integer(bxl[j]));
      var proms := NewArr;
      for var i := 0 to ArrLen(keys) - 1 do proms.push(me.block(Integer(keys[i])));
      result := PromiseAll(proms).then(function (got: Variant): Variant
        begin
          var blocks := NewMap;
          var any := false;
          for var i := 0 to ArrLen(keys) - 1 do
          begin
            blocks.set(keys[i], got[i]);
            if Truthy(got[i]) then any := true;
          end;
          var &out := U8(maskN * maskN);
          if not any then exit(&out);
          var lin := LIN;
          var texel := function (xx, yy: Integer): Float
            begin
              xx := wrapX(xx);
              yy := clampY(yy);
              var p := blocks.get(first + (yy div bb) * cols + (xx div bb));
              if Truthy(p) then result := JNum(lin[p[(yy mod bb) * bb + (xx mod bb)]]) else result := 0;
            end;
          var hasMask := Truthy(mask);
          for var py := 0 to maskN - 1 do
            for var px := 0 to maskN - 1 do
            begin
              var i := py * maskN + px;
              if hasMask and (JNum(mask[i * 4]) > 127) then continue;
              var sum: Float := 0;
              for var ty := py * taps to (py + 1) * taps - 1 do
              begin
                var y0 := ys0[ty]; var fy := ysf[ty];
                for var tx := px * taps to (px + 1) * taps - 1 do
                begin
                  var x0 := xs0[tx]; var fx := xsf[tx];
                  var top := texel(x0, y0) * (1 - fx) + texel(x0 + 1, y0) * fx;
                  var bot := texel(x0, y0 + 1) * (1 - fx) + texel(x0 + 1, y0 + 1) * fx;
                  sum := sum + RT(top * (1 - fy) + bot * fy);
                end;
              end;
              &out[i] := Min(255, MathFloor((sum / (taps * taps)) * 255 + 0.5));
            end;
          result := &out;
        end);
    end);
end;

function TNightLights.grid(lat0, lon0: Float; n: Integer; cell: Float): Variant;
begin
  var me := Self;
  result := init.then(function (x: Variant): Variant
    begin
      var cols := me.levels[0][0]; var rows := me.levels[0][1]; var deg := me.levels[0][2]; var first := me.levels[0][3];
      var bb := me.b;
      var ppd := bb / deg;
      var pxM := 111320 / ppd;
      var taps := Min(Max(Ceil(cell / pxM) + 1, 2), 6);
      var mdeg := 180 / (PI * 6371008.8);
      var coslat := Max(Cos((lat0 * PI) / 180), 0.05);
      var half := n * 0.5;
      var W := cols * bb; var Hh := rows * bb;
      var ys: TIntArray := [];
      var xs: TIntArray := [];
      for var j := 0 to n * taps - 1 do
      begin
        var nmv := (half - j / taps - 0.5 / taps) * cell;
        ys.Add(Integer(Max(0, Min(Hh - 1, MathFloor((90 - RT(lat0 + nmv * mdeg)) * ppd)))));
      end;
      for var i := 0 to n * taps - 1 do
      begin
        var em := (i / taps + 0.5 / taps - half) * cell;
        var fx := MathFloor((lon0 + (em * mdeg) / coslat + 180) * ppd);
        xs.Add(Integer(RemEuclid(fx, W)));
      end;
      var keys := NewSet;
      var bys := NewSet; var bxs := NewSet;
      for var y in ys do bys.add(y div bb);
      for var xx in xs do bxs.add(xx div bb);
      asm for (const by of @bys) for (const bx of @bxs) (@keys).add(@first + by * @cols + bx); end;
      var ks: Variant;
      asm @ks = [...@keys]; end;
      var proms := NewArr;
      for var i := 0 to ArrLen(ks) - 1 do proms.push(me.block(Integer(ks[i])));
      result := PromiseAll(proms).then(function (got: Variant): Variant
        begin
          var blocks := NewMap;
          for var i := 0 to ArrLen(ks) - 1 do blocks.set(ks[i], got[i]);
          var lin := LIN;
          var &out := F32(n * n);
          for var j := 0 to n - 1 do
            for var i := 0 to n - 1 do
            begin
              var sum: Float := 0;
              for var ty := 0 to taps - 1 do
              begin
                var y := ys[j * taps + ty];
                var row := first + (y div bb) * cols;
                var yo := (y mod bb) * bb;
                for var tx := 0 to taps - 1 do
                begin
                  var xx := xs[i * taps + tx];
                  var p := blocks.get(row + (xx div bb));
                  if Truthy(p) then sum := sum + JNum(lin[p[yo + (xx mod bb)]]);
                end;
              end;
              &out[j * n + i] := sum / (taps * taps);
            end;
          result := &out;
        end);
    end);
end;

function mipChain1(data: Variant; size: Integer): Variant;
begin
  var &out := Arr([data]);
  var s := size; var cur := data;
  while s > 1 do
  begin
    var h := s shr 1;
    var nxt := U8(h * h);
    for var y := 0 to h - 1 do
      for var x := 0 to h - 1 do
      begin
        var a := 2 * y * s + 2 * x;
        nxt[y * h + x] := (Integer(cur[a]) + Integer(cur[a + 1]) + Integer(cur[a + s]) + Integer(cur[a + s + 1]) + 2) shr 2;
      end;
    &out.push(nxt);
    cur := nxt;
    s := h;
  end;
  result := &out;
end;

end.
