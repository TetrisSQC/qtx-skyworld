unit sw.skyglow;

// 1:1 port of NativeJS/src/skyglow.js and skyglow_worker.js (role `skyglow`)
// City light in the air at night (port of src/skyglow.rs): the light of the
// towns around (NASA Black Marble, terrain/nightlights.js) as a map of the
// light rising off the ground, blurred more for each layer of air higher up.
// The haze and the clouds scatter it (render/clouds_wgsl.js city_up,
// glow_march), so a city sits under a dome of orange haze that shows from far
// away and brightens as you fly into it.
//
// buildGlow runs in the skyglow worker; the main thread asks for a new map
// when the camera has moved MOVE metres from the last one's centre.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.workers, sw.terrain.nightlights;

const
  // cells across the map (JS `N`)
  GLOW_N = 256;
  // side of a cell (m): the map covers about 300 km
  GLOW_CELL = 1200;
  // how far the camera may move from the map's centre before it is redrawn (m) (JS `MOVE`)
  GLOW_MOVE = 25000;

// separable Gaussian, zero outside
function blur(src: Variant; n: Integer; sigma: Float): Variant;
// f32 to IEEE half (the values here are small and positive)
function f16(v: Float): Integer;
// The map's texels (N x N RGBA16F as Uint16) from the ground's light grid (N x N, north row first).
function glowTexels(raw: Variant): Variant;
// the worker (skyglow_worker.js): {url, lat, lon, id} -> {id, px} or {id, error}
procedure SkyglowWorkerMain;

implementation

// blur (Gaussian sigma, cells) of channels 1..3: the light that reaches about 1.5, 4.5 and 15 km up; channel 0 barely blurred
function SIGMA: TVec;
begin
  result := [0.7, 1.0, 3.0, 10.0];
end;

function blurPass(srcA: Variant; nn: Integer; const kk: TFloatArray; rr: Integer; hz: Boolean): Variant;
begin
  var dst := F32(nn * nn);
  var kLen := kk.Length;
  asm
    {
      const a = @srcA, b = @dst, k = @kk, n = @nn, r = @rr, horiz = @hz, kn = @kLen;
      for (let y = 0; y < n; y++)
        for (let x = 0; x < n; x++) {
          let s = 0;
          for (let j = 0; j < kn; j++) {
            const o = j - r;
            const u = horiz ? x + o : x, v = horiz ? y : y + o;
            if (u >= 0 && u < n && v >= 0 && v < n) s += a[v * n + u] * k[j];
          }
          b[y * n + x] = s;
        }
    }
  end;
  result := dst;
end;

function blur(src: Variant; n: Integer; sigma: Float): Variant;
begin
  var r := Ceil(sigma * 3);
  var k: TFloatArray := [];
  var ks: Float := 0;
  for var i := -r to r do
  begin
    var v := Exp(-(i * i) / (2 * sigma * sigma));
    k.Add(v);
    ks := ks + v;
  end;
  for var i := 0 to k.Length - 1 do k[i] := k[i] / ks;
  result := blurPass(blurPass(src, n, k, r, true), n, k, r, false);
end;

function f16(v: Float): Integer;
begin
  asm
    {
      const f = new Float32Array([@v]);
      const b = new Uint32Array(f.buffer)[0];
      const sign = (b >>> 16) & 0x8000;
      const exp = ((b >>> 23) & 0xff) - 127 + 15;
      const man = b & 0x7fffff;
      if (exp <= 0) {
        if (exp < -10) @result = sign;
        else {
          const m = (man | 0x800000) >>> (1 - exp);
          @result = sign | ((m + 0x1000) >>> 13);
        }
      } else if (exp >= 31) @result = sign | 0x7bff;
      else @result = sign | (exp << 10) | Math.min((man + 0x1000) >>> 13, 0x3ff);
    }
  end;
end;

function glowTexels(raw: Variant): Variant;
begin
  var chans := NewArr;
  for var s in SIGMA do chans.push(blur(raw, GLOW_N, s));
  var px := U16(GLOW_N * GLOW_N * 4);
  for var i := 0 to GLOW_N * GLOW_N - 1 do
    for var c := 0 to 3 do px[i * 4 + c] := f16(chans[c][i]);
  result := px;
end;

var FLights: TNightLights;

procedure SkyglowWorkerMain;
begin
  FLights := nil;
  OnMainMessage(procedure (m: Variant)
    begin
      var url := JStr(m.data.url);
      var lat: Float := m.data.lat;
      var lon: Float := m.data.lon;
      var id := m.data.id;
      try
        if FLights = nil then FLights := TNightLights.Create(url);
        FLights.grid(lat, lon, GLOW_N, GLOW_CELL).then(function (raw: Variant): Variant
          begin
            var px := glowTexels(raw);
            PostToMain(O(['id', id, 'px', px]), Arr([px.buffer]));
            result := JNull;
          end, function (e: Variant): Variant
          begin
            var msg: String;
            asm @msg = String((@e) && (@e).message || @e); end;
            PostToMain(O(['id', id, 'error', msg]));
            result := JNull;
          end);
      except
        on e: Exception do PostToMain(O(['id', id, 'error', ErrText(e)]));
      end;
    end);
end;

end.
