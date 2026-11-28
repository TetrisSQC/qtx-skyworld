unit sw.render.precip;

// 1:1 port of NativeJS/src/render/precip.js
// What falls and flashes around the camera (the web counterpart of the Rust
// precip pass): rain streaks and snowflakes in boxes that wrap round the
// camera (sw.storm TRainField moves them with the wind and against the
// camera's motion), lightning channels (TLightning `segments`) and
// the light a flash throws into the air and the clouds (TLightning `globals`).
//
// Runs as a renderer layer in `post`, after the clouds are composited into
// the HDR target: everything is blended onto it and hidden behind the scene
// by the resolved distance target (km), so it needs no depth buffer and no
// MSAA. The water on the windows is drawn by the aircraft's glass shader
// (shaders fs_glass) from weather.glass.
// The shader is sw.render.precip_wgsl (generated; RAIN_N etc. are PRECIP_* there).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.webgpu, sw.render.renderer, sw.render.precip_wgsl, sw.storm, sw.weather;

type
  TCamAglFn = function: Float;

  TPrecipLayer = class(TRenderLayer)
  public
    r: TRenderer;
    wx: TWeather;
    camAgl: TCamAglFn;
    enabled: Boolean;
    rain, snow: TRainField;
    // JS lastT null: hasLastT false
    lastT: Float;
    hasLastT: Boolean;
    u, segData, flashData: Variant;
    nSegs, flashes: Integer;
    drops: Boolean;
    // rain and snow at the camera now, 0..1 (main: for the sound)
    rainNow, snowNow: Float;
    // JS fall undefined: hasFall false
    // JS fall (the field would hide sw.storm FALL)
    fallHere, share, fallAt: Float;
    hasFall: Boolean;
    ub, segBuf, layout, pDrop, pChan, pFlash, group, groupDist: Variant;
    // opts.camAgl() -> camera height above the ground (m); nil: 500
    constructor Create(renderer: TRenderer; weather: TWeather; acamAgl: TCamAglFn = nil);
    procedure prepare(f: Variant); override;
    procedure post(enc, f, targets: Variant); override;
  end;

implementation

function U_FLOATS: Integer; begin result := 4 * (12 + 2 * MAX_FLASHES); end;

function agl500: Float; begin result := 500; end;

constructor TPrecipLayer.Create(renderer: TRenderer; weather: TWeather; acamAgl: TCamAglFn = nil);
begin
  r := renderer;
  wx := weather;
  if Assigned(acamAgl) then camAgl := acamAgl else camAgl := agl500;
  &label := 'Niederschlag';
  hasPrepare := true;
  hasPost := true;
  enabled := true;
  rain := TRainField.Create(FALL);
  snow := TRainField.Create(FLAKE_FALL);
  hasLastT := false;
  lastT := 0;
  u := F32(U_FLOATS);
  segData := F32(MAX_SEGS * 8);
  flashData := F32(8 * MAX_FLASHES);
  nSegs := 0;
  drops := false;
  flashes := 0;
  rainNow := 0;
  snowNow := 0;
  hasFall := false;
  fallHere := 0;
  share := 0;
  fallAt := -1;

  var d := renderer.device;
  ub := d.createBuffer(BufferDesc(U_FLOATS * 4, BU_UNIFORM or BU_COPY_DST));
  segBuf := d.createBuffer(BufferDesc(Integer(segData.byteLength), BU_STORAGE or BU_COPY_DST));
  layout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_VERTEX or SS_FRAGMENT, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'unfilterable-float'])]),
    O(['binding', 2, 'visibility', SS_VERTEX, 'buffer', O(['type', 'read-only-storage'])])])]));
  var &mod := d.createShaderModule(ShaderDesc(PRECIP_WGSL, 'precip'));
  var pl := d.createPipelineLayout(O(['bindGroupLayouts', Arr([renderer.globalsLayout, layout])]));
  // premultiplied: the drops cover a little, the light only adds
  var blend := O([
    'color', O(['srcFactor', 'one', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add']),
    'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])]);
  var pipe := function (vs, fs, lbl: String): Variant
    begin
      result := d.createRenderPipeline(O([
        'label', lbl,
        'layout', pl,
        'vertex', O(['module', &mod, 'entryPoint', vs]),
        'fragment', O(['module', &mod, 'entryPoint', fs, 'targets', Arr([O(['format', HDR, 'blend', blend])])]),
        'primitive', O(['topology', 'triangle-list', 'cullMode', 'none'])]));
    end;
  pDrop := pipe('vs_drop', 'fs_drop', 'precip drops');
  pChan := pipe('vs_chan', 'fs_chan', 'lightning');
  pFlash := pipe('vs_full', 'fs_flash', 'lightning glow');
  group := JNull;
  groupDist := JNull;
end;

procedure TPrecipLayer.prepare(f: Variant);
begin
  var t := JNum(f.time);
  var dt: Float := 0;
  if hasLastT then dt := Max(0, Min(t - lastT, 0.1));
  lastT := t;
  hasLastT := true;
  var cam := TVec(f.cam);
  var agl := Max(camAgl(), 0);
  var alt := posToLla(cam)[2];
  // what falls here: rain, and the share of it that is snow at this height
  // (rain and snow change slowly: looked up a few times a second; nothing when no rain is set anywhere)
  var anyRain := Truthy(wx.rainSet) or (wx.deck > 0) or (wx.cells.Length > 0) or (wx.placed.Length > 0);
  if (not enabled) or (not anyRain) then
  begin
    fallHere := 0;
    hasFall := true;
  end
  else if (not hasFall) or (t - fallAt > 0.25) then
  begin
    fallAt := t;
    fallHere := wx.rainAt(cam, agl, wx.time);
    hasFall := true;
    share := wx.snowShareAt(alt);
  end;
  rainNow := fallHere * (1 - share);
  snowNow := fallHere * share;
  var wind := wx.wind(cam, agl, wx.time);
  rain.step(dt, cam, wind);
  snow.step(dt, cam, wind);
  var en := enu(cam);
  var e := en[0]; var n := en[1]; var up := en[2];
  var loc := function (const v: TVec): TVec
    begin
      result := [v[0] * e[0] + v[1] * e[1] + v[2] * e[2], v[0] * n[0] + v[1] * n[1] + v[2] * n[2], v[0] * up[0] + v[1] * up[1] + v[2] * up[2]];
    end;
  // light the drops catch: the sky's, a bit of the sun's, darker under the storm
  var sunUp := JNum(f.sun[0]) * up[0] + JNum(f.sun[1]) * up[1] + JNum(f.sun[2]) * up[2];
  var day := Min(Max((sunUp + 0.08) / 0.3, 0), 1);
  var shade := 1 - 0.7 * wx.shadeAt(cam);
  // lightning: the channels and the lit spans
  var nf := 0;
  if enabled then nf := wx.lightning.globals(cam, dt, flashData);
  flashes := nf;
  var flashAll: Float := 0;
  var fd := flashData;
  for var i := 0 to nf - 1 do
  begin
    var o := i * 8;
    var mx := (JNum(fd[o]) + JNum(fd[o + 4])) / 2; var my := (JNum(fd[o + 1]) + JNum(fd[o + 5])) / 2; var mz := (JNum(fd[o + 2]) + JNum(fd[o + 6])) / 2;
    var dkm := Hypot3(mx, my, mz) / 1000;
    flashAll := flashAll + RT(JNum(fd[o + 3]) * 0.6 / (1 + Pow(dkm / 6, 2)));
  end;
  if enabled then nSegs := wx.lightning.segments(cam, dt, segData) else nSegs := 0;
  var amb := (0.04 + 0.9 * day) * shade + flashAll * 1.5;
  u.fill(0);
  var streak := RT(1) / 60 + 0.004;
  var lr := loc(rain.rel); var lsn := loc(snow.rel);
  u.set(Arr([rain.off[0], rain.off[1], rain.off[2], Min(rainNow * 1.2, 1)]), 0);
  u.set(Arr([lr[0], lr[1], lr[2], streak]), 4);
  u.set(Arr([snow.off[0], snow.off[1], snow.off[2], Min(snowNow * 1.5, 1)]), 8);
  u.set(Arr([lsn[0], lsn[1], lsn[2], streak]), 12);
  u.set(Arr([e[0], e[1], e[2], 0]), 16);
  u.set(Arr([n[0], n[1], n[2], 0]), 20);
  u.set(Arr([up[0], up[1], up[2], 0]), 24);
  u.set(Arr([flashAll * 0.4, FMod(t, 3600), nf, r.size[1]]), 28);
  u.set(Arr([amb * 0.55, amb * 0.58, amb * 0.62, 0]), 32);
  u.set(fd.subarray(0, 8 * MAX_FLASHES), 48);
  var dv := r.device;
  dv.queue.writeBuffer(ub, 0, u);
  if nSegs > 0 then dv.queue.writeBuffer(segBuf, 0, segData, 0, nSegs * 8);
  drops := (JNum(u[3]) > 0) or (JNum(u[11]) > 0);
end;

procedure TPrecipLayer.post(enc, f, targets: Variant);
begin
  if (not drops) and (nSegs = 0) and (flashes = 0) then exit;
  var hdrT := targets.hdr; var distT := targets.dist;
  if not SameValue(groupDist, distT) then
  begin
    groupDist := distT;
    group := r.device.createBindGroup(O([
      'layout', layout,
      'entries', Arr([
        BindBuffer(0, ub),
        O(['binding', 1, 'resource', distT.createView()]),
        BindBuffer(2, segBuf)])]));
  end;
  var p := enc.beginRenderPass(O(['label', 'precip', 'colorAttachments', Arr([O(['view', hdrT.createView(), 'loadOp', 'load', 'storeOp', 'store'])])]));
  p.setBindGroup(0, r.globalsGroup);
  p.setBindGroup(1, group);
  if flashes > 0 then
  begin
    p.setPipeline(pFlash);
    p.draw(3);
  end;
  if drops then
  begin
    p.setPipeline(pDrop);
    p.draw(6, PRECIP_RAIN_N + PRECIP_SNOW_N);
  end;
  if nSegs > 0 then
  begin
    p.setPipeline(pChan);
    p.draw(6, nSegs);
  end;
  p.&end();
end;

end.
