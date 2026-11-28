unit sw.airfield.level;

// 1:1 port of NativeJS/src/airfield/level.js
// Levelled airfield pavement (port of sources.rs `level_airfield`): the
// elevation data under a runway is bumpy, a metre every fifty metres, enough
// to throw an aircraft about on its take-off run. Over every paved spot
// (runways, taxiways, aprons, helipads) the ground takes a Gaussian mean of
// the paved ground around it, easing back to the raw data at the edges; each
// runway then takes the profile along its centreline smoothed over ~250 m
// (its steady slope kept), right across its width.
//
// The result is a patch on the airfield's local grid: a weight W and a
// target T per node, so that the levelled height of any point is
//   raw + W (T - raw)
// with W = 1 on the pavement (exactly T, the same surface the airfield
// decals are draped on) and 0 away from it (the raw data untouched).
//
// The grids are Float32Arrays (Variant) as in the JS: every store rounds to
// float32, and the results only match bit for bit if they do here too.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.mvt;

// separable box blur with clamped edges, `passes` times (three make a near-Gaussian)
function boxBlur(src: Variant; nx, ny, r, passes: Integer): Variant;
// separable square min (or, with sign -1, max) filter of radius r cells, clamped edges
function minFilter(src: Variant; nx, ny, r: Integer; sign: Integer = 1): Variant;
// Morphological opening (min, then max filter).
function opening(src: Variant; nx, ny, r: Integer): Variant;
// half the width of a runway's strip (m) by its length (ICAO Annex 14, instrument runways)
function stripHalfWidth(len: Float): Float;
// Level an airfield (sw.airfield.geo Geo with its raw hgrid): {lo, step, nx, ny, F, T, W}.
function levelGeo(g: Variant): Variant;
// The terrain's share of a levelled airfield (or null).
function terrainPatch(g: Variant; key: Variant): Variant;
// Does a patch reach into the lat/lon rectangle (radians)?
function patchTouches(p: Variant; latS, latN, lonW, lonE: Float): Boolean;
// The levelled height (m) at lat/lon (radians) over raw height `raw`.
function applyLevel(patches: Variant; lat, lon, raw: Float): Float;

implementation

function boxBlur(src: Variant; nx, ny, r, passes: Integer): Variant;
begin
  var a := F32(src);
  var b := F32(ArrLen(a));
  var w := 2 * r + 1;
  for var p := 0 to passes - 1 do
    for var pass := 0 to 1 do
    begin
      var horiz := pass = 0;
      var nl, n: Integer;
      if horiz then begin nl := ny; n := nx; end else begin nl := nx; n := ny; end;
      for var line := 0 to nl - 1 do
      begin
        var at := function (k: Integer): Integer
          begin
            if horiz then result := line * nx + k else result := k * nx + line;
          end;
        var s: Float := JNum(a[at(0)]) * r;
        for var k := 0 to Min(r, n - 1) do s := s + JNum(a[at(k)]);
        if r > n - 1 then s := s + JNum(a[at(n - 1)]) * (r - (n - 1));
        for var k := 0 to n - 1 do
        begin
          b[at(k)] := s / w;
          s := s + RT(JNum(a[at(Min(k + r + 1, n - 1))]) - JNum(a[at(Max(k - r, 0))]));
        end;
      end;
      var t := a; a := b; b := t;
    end;
  result := a;
end;

function sm(w: Float): Float; begin result := w * w * (3 - 2 * w); end;

function minFilter(src: Variant; nx, ny, r: Integer; sign: Integer = 1): Variant;
begin
  var a := F32(src); var b := F32(ArrLen(a));
  for var j := 0 to ny - 1 do
    for var i := 0 to nx - 1 do
    begin
      var m := Inf;
      for var o := Max(0, i - r) to Min(nx - 1, i + r) do
      begin
        var v := sign * JNum(a[j * nx + o]);
        if v < m then m := v;
      end;
      b[j * nx + i] := sign * m;
    end;
  for var j := 0 to ny - 1 do
    for var i := 0 to nx - 1 do
    begin
      var m := Inf;
      for var o := Max(0, j - r) to Min(ny - 1, j + r) do
      begin
        var v := sign * JNum(b[o * nx + i]);
        if v < m then m := v;
      end;
      a[j * nx + i] := sign * m;
    end;
  result := a;
end;

function opening(src: Variant; nx, ny, r: Integer): Variant;
begin
  result := minFilter(minFilter(src, nx, ny, r), nx, ny, r, -1);
end;

function stripHalfWidth(len: Float): Float;
begin
  if len >= 1800 then exit(150);
  if len >= 1200 then exit(75);
  if len >= 800 then exit(40);
  result := 30;
end;

function levelGeo(g: Variant): Variant;
begin
  var nx := Round(JNum(g.hn[0])); var ny := Round(JNum(g.hn[1]));
  var step := JNum(g.hstep);
  var lo := TVec(g.hx);
  var Hg := g.hgrid;
  var N := nx * ny;
  // paved mask on the nodes (node i,j sits at the centre of raster pixel i,j)
  var m8 := U8(N);
  var px := function (p: Variant): Variant
    begin
      result := Arr([(JNum(p[0]) - lo[0]) / step + 0.5, (JNum(p[1]) - lo[1]) / step + 0.5]);
    end;
  for var ai := 0 to ArrLen(g.aprons) - 1 do
  begin
    var a := g.aprons[ai];
    var rings := NewArr;
    for var ri := 0 to ArrLen(a) - 1 do
    begin
      var ring := NewArr;
      for var q := 0 to ArrLen(a[ri]) - 1 do ring.push(px(a[ri][q]));
      rings.push(ring);
    end;
    fillRings(m8, nx, ny, rings, 1);
  end;
  for var hi := 0 to ArrLen(g.helipads) - 1 do
  begin
    var c := TVec(g.helipads[hi][0]); var r := JNum(g.helipads[hi][1]);
    var ring := NewArr;
    for var k := 0 to 15 do ring.push(px(Arr([c[0] + Cos((k / 16) * 2 * PI) * r, c[1] + Sin((k / 16) * 2 * PI) * r])));
    fillRings(m8, nx, ny, Arr([ring]), 1);
  end;
  var thick := procedure (pts: Variant; hw: Float)
    begin
      for var s := 0 to ArrLen(pts) - 2 do
      begin
        var a := TVec(pts[s]); var b := TVec(pts[s + 1]);
        var i0 := Max(Floor((Min(a[0], b[0]) - hw - lo[0]) / step), 0); var i1 := Min(Ceil((Max(a[0], b[0]) + hw - lo[0]) / step), nx - 1);
        var j0 := Max(Floor((Min(a[1], b[1]) - hw - lo[1]) / step), 0); var j1 := Min(Ceil((Max(a[1], b[1]) + hw - lo[1]) / step), ny - 1);
        var dx := b[0] - a[0]; var dy := b[1] - a[1];
        var dd := Max(dx * dx + dy * dy, 1e-6);
        for var j := j0 to j1 do
          for var i := i0 to i1 do
          begin
            var qx := lo[0] + i * step - a[0]; var qy := lo[1] + j * step - a[1];
            var t := Max(0, Min(1, (qx * dx + qy * dy) / dd));
            var ex := qx - dx * t; var ey := qy - dy * t;
            if ex * ex + ey * ey < hw * hw then m8[j * nx + i] := 1;
          end;
      end;
    end;
  for var ti := 0 to ArrLen(g.taxiways) - 1 do thick(g.taxiways[ti][0], JNum(g.taxiways[ti][1]) * 0.5 + 4);
  for var ri := 0 to ArrLen(g.runways) - 1 do thick(Arr([g.runways[ri].a, g.runways[ri].b]), JNum(g.runways[ri].width) * 0.5 + 4);
  var mask := F32(m8);

  // the paved ground's own mean round each spot
  var r := Max(2, Min(12, Round(MathRound(42 / step / 1.1))));
  var hm := F32(N);
  for var k := 0 to N - 1 do hm[k] := JNum(Hg[k]) * JNum(mask[k]);
  var bh := boxBlur(hm, nx, ny, r, 3); var bm := boxBlur(mask, nx, ny, r, 3);
  var soft := boxBlur(mask, nx, ny, Max(1, Min(4, Round(MathRound(15 / step)))), 2);
  var Fg := F32(Hg);
  var Wg := F32(N);
  for var k := 0 to N - 1 do
  begin
    var bmk := JNum(bm[k]);
    if bmk > 1e-3 then
    begin
      var w := sm(Min(JNum(soft[k]) * 2.2, 1));
      var fk := JNum(Fg[k]);
      Fg[k] := fk + (JNum(bh[k]) / bmk - fk) * w;
      Wg[k] := w;
    end;
  end;

  // runways: the centreline profile, its steady slope kept and the rest smoothed over ~250 m
  var sample := function (f: Variant; const p: TVec): Float
    begin
      var x := Max(0, Min((p[0] - lo[0]) / step, nx - 1.001)); var y := Max(0, Min((p[1] - lo[1]) / step, ny - 1.001));
      var x0 := Floor(x); var y0 := Floor(y);
      var fx := x - x0; var fy := y - y0;
      var i := y0 * nx + x0;
      var f0: Float := f[i]; var f1: Float := f[i + 1]; var f2: Float := f[i + nx]; var f3: Float := f[i + nx + 1];
      result := (f0 * (1 - fx) + f1 * fx) * (1 - fy) + (f2 * (1 - fx) + f3 * fx) * fy;
    end;
  // the ground round about, for the strip below: the raw data opened over ~120 m, smoothed
  var Eg := boxBlur(opening(Hg, nx, ny, Max(1, Round(MathRound(60 / step)))), nx, ny, Max(1, Round(MathRound(20 / step))), 2);
  for var rwi := 0 to ArrLen(g.runways) - 1 do
  begin
    var rw := g.runways[rwi];
    var L := JNum(rw.len);
    if L < 150 then continue;
    var d := TVec(rw.dir); var ra := TVec(rw.a); var rb := TVec(rw.b);
    var ns := Ceil(L / step) + 1;
    var ds := L / (ns - 1);
    var prof: TFloatArray := [];
    for var k := 0 to ns - 1 do prof.Add(sample(Fg, [ra[0] + d[0] * k * ds, ra[1] + d[1] * k * ds]));
    var mx := (ns - 1) * 0.5;
    var my: Float := 0;
    for var k := 0 to ns - 1 do my := my + prof[k];
    my := my / ns;
    var num: Float := 0; var den: Float := 0;
    for var k := 0 to ns - 1 do
    begin
      num := num + (k - mx) * (prof[k] - my);
      den := den + Pow(k - mx, 2);
    end;
    var slope := num / Max(den, 1);
    var line := function (k: Float): Float begin result := my + slope * (k - mx); end;
    for var k := 0 to ns - 1 do prof[k] := prof[k] - line(k);
    var sigma := 250 / ds;
    var reach := Floor(sigma * 3);
    var smooth: TFloatArray := [];
    for var k := 0 to ns - 1 do
    begin
      var s: Float := 0; var ws: Float := 0;
      for var o := -reach to reach do
      begin
        if (k + o < 0) or (k + o >= ns) then continue;
        var w := Exp(-0.5 * Pow(o / sigma, 2));
        s := s + prof[k + o] * w;
        ws := ws + w;
      end;
      smooth.Add(s / ws + line(k));
    end;
    var half := JNum(rw.width) * 0.5 + 8; var fade := 40;
    var pad := half + fade + step;
    var i0 := Max(Floor((Min(ra[0], rb[0]) - pad - lo[0]) / step), 0); var i1 := Min(Ceil((Max(ra[0], rb[0]) + pad - lo[0]) / step), nx - 1);
    var j0 := Max(Floor((Min(ra[1], rb[1]) - pad - lo[1]) / step), 0); var j1 := Min(Ceil((Max(ra[1], rb[1]) + pad - lo[1]) / step), ny - 1);
    for var j := j0 to j1 do
      for var i := i0 to i1 do
      begin
        var qx := lo[0] + i * step - ra[0]; var qy := lo[1] + j * step - ra[1];
        var t := Max(0, Min(L, qx * d[0] + qy * d[1]));
        var ex := qx - d[0] * t; var ey := qy - d[1] * t;
        var dist := Hypot2(ex, ey);
        if dist >= half + fade then continue;
        var w := sm(1 - Max(0, Min(1, (dist - half) / fade)));
        var kf := t / ds; var k0 := Min(Floor(kf), ns - 1); var f := kf - k0;
        var target := smooth[k0] * (1 - f) + smooth[Min(k0 + 1, ns - 1)] * f;
        var k := j * nx + i;
        var fk := JNum(Fg[k]);
        Fg[k] := fk + (target - fk) * w;
        Wg[k] := Max(JNum(Wg[k]), w);
      end;
    // The runway strip is graded and kept clear (ICAO Annex 14): see the JS.
    var Sw := stripHalfWidth(L); var ends := 60; var outR := 300;
    var sp := Sw + outR;
    var k0x := Max(Floor((Min(ra[0], rb[0]) - sp - ends - lo[0]) / step), 0); var k1x := Min(Ceil((Max(ra[0], rb[0]) + sp + ends - lo[0]) / step), nx - 1);
    var k0y := Max(Floor((Min(ra[1], rb[1]) - sp - ends - lo[1]) / step), 0); var k1y := Min(Ceil((Max(ra[1], rb[1]) + sp + ends - lo[1]) / step), ny - 1);
    for var j := k0y to k1y do
      for var i := k0x to k1x do
      begin
        var qx := lo[0] + i * step - ra[0]; var qy := lo[1] + j * step - ra[1];
        var along := qx * d[0] + qy * d[1];
        var across := Abs(qx * -d[1] + qy * d[0]);
        var beyond := Max(Max(0, -ends - along), along - L - ends);
        var off := Hypot2(Max(0, across - Sw), beyond);
        if off > outR then continue;
        var kf := Max(0, Min(L, along)) / ds; var k0 := Min(Floor(kf), ns - 1); var f := kf - k0;
        var base := smooth[k0] * (1 - f) + smooth[Min(k0 + 1, ns - 1)] * f;
        var k := j * nx + i;
        var cap := base + 1.5 + 0.03 * Min(across, Sw);
        if (across > half) or (beyond > 0) then cap := Min(cap, JNum(Eg[k]) + 2 + Max(0, half + fade - across) * 0.25);
        cap := cap + off;
        if JNum(Fg[k]) > cap then
        begin
          Fg[k] := cap;
          Wg[k] := 1;
        end;
      end;
  end;
  // the target that, weighted, gives the levelled height at the node
  var Tg := F32(Hg);
  for var k := 0 to N - 1 do
  begin
    var wk := JNum(Wg[k]);
    if wk > 0.02 then Tg[k] := JNum(Hg[k]) + (JNum(Fg[k]) - JNum(Hg[k])) / wk
    else
    begin
      Wg[k] := 0;
      Fg[k] := Hg[k];
    end;
  end;
  result := NewObj;
  result.lo := Arr([lo[0], lo[1]]);
  result.step := step;
  result.nx := nx;
  result.ny := ny;
  result.F := Fg;
  result.T := Tg;
  result.W := Wg;
end;

function terrainPatch(g: Variant; key: Variant): Variant;
begin
  var L := g.level;
  var lnx := Round(JNum(L.nx)); var lny := Round(JNum(L.ny));
  var i0 := lnx; var i1 := -1; var j0 := lny; var j1 := -1;
  for var j := 0 to lny - 1 do
    for var i := 0 to lnx - 1 do
      if JNum(L.W[j * lnx + i]) > 0 then
      begin
        if i < i0 then i0 := i;
        if i > i1 then i1 := i;
        if j < j0 then j0 := j;
        if j > j1 then j1 := j;
      end;
  if i1 < 0 then exit(JNull);
  i0 := Max(i0 - 1, 0);
  j0 := Max(j0 - 1, 0);
  i1 := Min(i1 + 1, lnx - 1);
  j1 := Min(j1 + 1, lny - 1);
  var nx := i1 - i0 + 1; var ny := j1 - j0 + 1;
  var T := F32(nx * ny); var W := F32(nx * ny);
  for var j := 0 to ny - 1 do
    for var i := 0 to nx - 1 do
    begin
      T[j * nx + i] := L.T[(j + j0) * lnx + i + i0];
      W[j * nx + i] := L.W[(j + j0) * lnx + i + i0];
    end;
  var lst := JNum(L.step);
  var lo: TVec := [JNum(L.lo[0]) + i0 * lst, JNum(L.lo[1]) + j0 * lst];
  var hi: TVec := [lo[0] + (nx - 1) * lst, lo[1] + (ny - 1) * lst];
  // lat/lon box from the corners (a few km: the tangent plane is near enough flat)
  var latS := Inf; var latN := -Inf; var lonW := Inf; var lonE := -Inf;
  var o := TVec(g.origin); var e := TVec(g.e); var n := TVec(g.n);
  var corners: TVecArray := [lo, hi, V2(lo[0], hi[1]), V2(hi[0], lo[1])];
  for var p in corners do
  begin
    var w: TVec := [o[0] + e[0] * p[0] + n[0] * p[1], o[1] + e[1] * p[0] + n[1] * p[1], o[2] + e[2] * p[0] + n[2] * p[1]];
    var rr := Hypot3(w[0], w[1], w[2]);
    var lat := ArcSin(w[2] / rr); var lon := ArcTan2(w[1], w[0]);
    latS := Min(latS, lat); latN := Max(latN, lat);
    lonW := Min(lonW, lon); lonE := Max(lonE, lon);
  end;
  var m := 20 / R;
  result := NewObj;
  result.key := key;
  result.origin := g.origin; result.e := g.e; result.n := g.n; result.u := g.u;
  result.lo := lo; result.step := lst; result.nx := nx; result.ny := ny; result.T := T; result.W := W;
  result.box := Arr([latS - m, latN + m, lonW - m, lonE + m]);
end;

function patchTouches(p: Variant; latS, latN, lonW, lonE: Float): Boolean;
begin
  var b := p.box;
  result := (JNum(b[0]) < latN) and (JNum(b[1]) > latS) and (JNum(b[2]) < lonE) and (JNum(b[3]) > lonW);
end;

function applyLevel(patches: Variant; lat, lon, raw: Float): Float;
begin
  var h := raw;
  var w0: TVec := [];
  for var pi_ := 0 to ArrLen(patches) - 1 do
  begin
    var p := patches[pi_];
    var b := p.box;
    if (lat < JNum(b[0])) or (lat > JNum(b[1])) or (lon < JNum(b[2])) or (lon > JNum(b[3])) then continue;
    if w0.Length = 0 then w0 := llaToPos(lat, lon, 0);
    var u := TVec(p.u); var o := TVec(p.origin); var pe := TVec(p.e); var pn := TVec(p.n);
    var s := R / Max(w0[0] * u[0] + w0[1] * u[1] + w0[2] * u[2], 1);
    var vx := w0[0] * s - o[0]; var vy := w0[1] * s - o[1]; var vz := w0[2] * s - o[2];
    var st := JNum(p.step); var pnx := Round(JNum(p.nx)); var pny := Round(JNum(p.ny));
    var fx := (vx * pe[0] + vy * pe[1] + vz * pe[2] - JNum(p.lo[0])) / st;
    var fy := (vx * pn[0] + vy * pn[1] + vz * pn[2] - JNum(p.lo[1])) / st;
    if (fx < 0) or (fy < 0) or (fx > pnx - 1) or (fy > pny - 1) then continue;
    var x0 := Min(Floor(fx), pnx - 2); var y0 := Min(Floor(fy), pny - 2);
    var ax := fx - x0; var ay := fy - y0;
    var i := y0 * pnx + x0;
    var Wg := p.W;
    var w := (JNum(Wg[i]) * (1 - ax) + JNum(Wg[i + 1]) * ax) * (1 - ay) + (JNum(Wg[i + pnx]) * (1 - ax) + JNum(Wg[i + pnx + 1]) * ax) * ay;
    if w <= 0 then continue;
    var Tg := p.T;
    var t := (JNum(Tg[i]) * (1 - ax) + JNum(Tg[i + 1]) * ax) * (1 - ay) + (JNum(Tg[i + pnx]) * (1 - ax) + JNum(Tg[i + pnx + 1]) * ax) * ay;
    h := h + w * (t - h);
  end;
  result := h;
end;

end.
