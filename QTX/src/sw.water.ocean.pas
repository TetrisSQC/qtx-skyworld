unit sw.water.ocean;

// 1:1 port of NativeJS/src/water/ocean.js
// Wind-driven ocean waves on the GPU (port of the GPU half of src/ocean.rs):
// three tiling cascades rebuilt every frame by inverse FFT into a 6-layer
// rgba16float texture array with mips, read by the terrain shader's water.
// The CPU twin (sw.water.spectrum TOcean) keeps the parameters and the
// largest cascade for `height(pos)` (the ground the physics floats on).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.webgpu, sw.water.spectrum, sw.water.ocean_wgsl;

type
  TOceanGpu = class
  public
    device: Variant;
    cpu: TOcean;
    // set by setWind; null: read window.ff.weather
    windSpeed: Variant;
    windFrom: Float;
    prevCam: TVec;
    off: TVec;
    lastT: Variant;
    east, north: TVec;
    ub, noiseBuf, specBuf, tex, view: Variant;
    pRows, pCols, pMip, bgRows, bgCols: Variant;
    bgMips: Variant;
    u: Variant;
    constructor Create(adevice: Variant);
    // the weather's surface wind: speed (m/s) and the compass direction it blows from (deg)
    procedure setWind(speedMs, fromDeg: Float);
    // CPU height of the long waves at a planet-frame point (m)
    function height(const p: TVec): Float;
    // advance to frame f (needs f.cam, f.time) and run the FFT (own submit, before the main pass)
    procedure update(f: Variant);
    // The terrain shader's ocean constants (shaders TERRAIN_WATER `TG`) into out (a Float32Array) at `at`.
    procedure globals(&out: Variant; at: Integer);
  end;

implementation

constructor TOceanGpu.Create(adevice: Variant);
begin
  device := adevice;
  var d := adevice;
  cpu := TOcean.Create;
  windSpeed := JNull;
  windFrom := 248;
  prevCam := [];
  off := [0.0, 0.0];
  lastT := JNull;

  ub := d.createBuffer(BufferDesc(8 * 16, BU_UNIFORM or BU_COPY_DST));
  var nz := cpu.noise;
  noiseBuf := d.createBuffer(BufferDesc(Integer(nz.byteLength), BU_STORAGE or BU_COPY_DST));
  d.queue.writeBuffer(noiseBuf, 0, nz);
  specBuf := d.createBuffer(BufferDesc(3 * 4 * N * N * 8, BU_STORAGE));
  var td := NewObj;
  td.&label := 'ocean';
  td.size := Arr([N, N, 6]);
  td.format := 'rgba16float';
  td.mipLevelCount := MIPS;
  td.usage := TU_STORAGE_BINDING or TU_TEXTURE_BINDING;
  tex := d.createTexture(td);
  // the whole chain, for sampling
  var vd := NewObj;
  vd.dimension := '2d-array';
  view := tex.createView(vd);

  var fft := d.createShaderModule(ShaderDesc(OCEAN_FFT, 'ocean fft'));
  pRows := d.createComputePipeline(ComputeDesc('ocean rows', fft, 'rows'));
  pCols := d.createComputePipeline(ComputeDesc('ocean cols', fft, 'cols'));
  var tx := tex;
  var lvl := function (m: Integer): Variant
    begin
      var o := NewObj;
      o.dimension := '2d-array';
      o.baseMipLevel := m;
      o.mipLevelCount := 1;
      result := tx.createView(o);
    end;
  var g1 := NewObj;
  g1.layout := pRows.getBindGroupLayout(0);
  g1.entries := Arr([BindBuffer(0, ub), BindBuffer(1, noiseBuf), BindBuffer(2, specBuf)]);
  bgRows := d.createBindGroup(g1);
  var g2 := NewObj;
  g2.layout := pCols.getBindGroupLayout(0);
  g2.entries := Arr([BindBuffer(0, ub), BindBuffer(2, specBuf), BindRes(3, lvl(0))]);
  bgCols := d.createBindGroup(g2);
  var mipMod := d.createShaderModule(ShaderDesc(OCEAN_MIP, 'ocean mip'));
  pMip := d.createComputePipeline(ComputeDesc('ocean mip', mipMod, 'mip'));
  bgMips := NewArr;
  for var m := 1 to MIPS - 1 do
  begin
    var g := NewObj;
    g.layout := pMip.getBindGroupLayout(0);
    g.entries := Arr([BindRes(0, lvl(m - 1)), BindRes(1, lvl(m))]);
    bgMips.push(d.createBindGroup(g));
  end;
  u := F32(8 * 4);
end;

procedure TOceanGpu.setWind(speedMs, fromDeg: Float);
begin
  windSpeed := speedMs;
  windFrom := fromDeg;
end;

function TOceanGpu.height(const p: TVec): Float;
begin
  result := cpu.height(p);
end;

procedure TOceanGpu.update(f: Variant);
begin
  var cam := TVec(f.cam);
  var t: Float;
  if IsNullish(f.time) then t := PerfNow / 1000 else t := JNum(f.time);
  var dt: Float := 0;
  if not IsNullish(lastT) then dt := Max(0, Min(t - JNum(lastT), 0.25));
  lastT := t;
  var en := enu(cam);
  var e := en[0]; var nv := en[1];
  if prevCam.Length > 0 then
  begin
    var dl: TVec := [cam[0] - prevCam[0], cam[1] - prevCam[1], cam[2] - prevCam[2]];
    if Hypot3(dl[0], dl[1], dl[2]) < 5000 then
    begin
      off[0] := FMod(FMod(off[0] + dl[0] * e[0] + dl[1] * e[1] + dl[2] * e[2], WRAP) + WRAP, WRAP);
      off[1] := FMod(FMod(off[1] + dl[0] * nv[0] + dl[1] * nv[1] + dl[2] * nv[2], WRAP) + WRAP, WRAP);
    end;
  end;
  prevCam := cam;
  var wind: Float; var from := windFrom;
  if IsNullish(windSpeed) then
  begin
    var w: Variant;
    asm @w = (typeof window !== 'undefined' && window.ff) ? window.ff.weather : null; end;
    if IsNullish(w) then
    begin
      wind := 5;
      from := 248;
    end else
    begin
      wind := JNum(Coalesce(w.windSpeed, 5));
      from := JNum(Coalesce(w.windFrom, 248));
    end;
  end else wind := JNum(windSpeed);
  var r := Hypot3(cam[0], cam[1], cam[2]);
  cpu.update(dt, t, wind, from, cam[2] / r, cam, e, nv, [off[0], off[1]]);
  east := e;
  north := nv;

  var s := cpu.spec;
  var sz := SIZES; var ch := CHOP;
  for var c := 0 to 2 do
  begin
    var b := band(c);
    u.set(Arr([sz[c], b[0], Min(b[1], 1e6), ch[c]]), c * 4);
  end;
  u.set(Arr([cpu.wind, s.wp, s.alpha, s.gamma]), 12);
  u.set(Arr([s.swp, s.salpha, s.sgamma, s.sbeta]), 16);
  u.set(Arr([s.dir[0], s.dir[1], s.sdir[0], s.sdir[1]]), 20);
  u.set(Arr([cpu.t, (2 * PI) / PERIOD, s.tail, dt]), 24);
  var d := device;
  d.queue.writeBuffer(ub, 0, u);
  var ed := NewObj;
  ed.&label := 'ocean';
  var enc := d.createCommandEncoder(ed);
  var pd := NewObj;
  pd.&label := 'ocean fft';
  var p := enc.beginComputePass(pd);
  p.setPipeline(pRows);
  p.setBindGroup(0, bgRows);
  p.dispatchWorkgroups(N, 3);
  p.setPipeline(pCols);
  p.setBindGroup(0, bgCols);
  p.dispatchWorkgroups(N, 3);
  p.setPipeline(pMip);
  for var m := 1 to MIPS - 1 do
  begin
    var nn := Max(1, N shr m);
    p.setBindGroup(0, bgMips[m - 1]);
    p.dispatchWorkgroups(Ceil(nn / 8), Ceil(nn / 8), 6);
  end;
  p.&end();
  d.queue.submit(Arr([enc.finish()]));
end;

procedure TOceanGpu.globals(&out: Variant; at: Integer);
begin
  var c := cpu;
  &out.set(Arr([off[0], off[1], c.dir[0], c.dir[1]]), at);
  &out.set(Arr([c.wind, c.hs, c.whitecaps, 1]), at + 4);
  &out.set(Arr([c.ripple[0], c.ripple[1], c.ripple[2], c.ripple[3]]), at + 8);
  var o := at + 12;
  for var k := 0 to 2 do
    for var m := 0 to MIPS - 1 do
    begin
      &out.set(c.lost[k][m], o);
      o := o + 4;
    end;
end;

end.
