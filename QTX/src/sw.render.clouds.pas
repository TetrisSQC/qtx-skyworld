unit sw.render.clouds;

// 1:1 port of NativeJS/src/render/clouds.js
// Volumetric cloud layer for the web renderer (port of the Rust cloud pass,
// render.rs + clouds.wgsl, without storm cells and the rain deck).
//
//   var clouds := TCloudLayer.Create(renderer, weather);
//   renderer.layers.Add(clouds);
//
// Each frame (renderer `post`, before the tonemap): the sky light, a cloud
// shadow map along the sun, a raymarch at reduced resolution (fresh jitter
// each frame) against the scene distance target, temporal accumulation by
// reprojection, and a full-resolution joint-bilateral upsample blended onto
// the HDR target that also puts the cloud shadows on the ground/aircraft.
// `prepare` writes the weather fields appended to Globals (wx, bytes 176..191:
// haze, cover, base, top) that COMMON's scatter()/sky_ambient() read.
// JS opts.scale is the field scaleK (a field `scale` would hide sw.math scale).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.webgpu, sw.render.renderer, sw.render.clouds_wgsl, sw.storm, sw.weather,
  sw.render.rainbow, sw.skyglow;

type
  TCloudLayer = class(TRenderLayer)
  public
    r: TRenderer;
    weather: TWeather;
    scaleK, maxHeight, quality: Float;
    enabled: Boolean;
    // cloud shadows on the ground and the aircraft
    shadows: Boolean;
    frame: Integer;
    // JS null: []
    prevVP, prevCam: TVec;
    flip: Integer;
    histOk: Boolean;
    size: TIntArray;
    u: Variant;
    active: Boolean;
    _warned: Boolean;
    _for: String;
    // JS _t (performance.now of the last frame; 0 = none)
    _t: Float;
    flashData: Variant;
    ubuf, &repeat, clampS, ambTex, smTex, cur, cdist, hist: Variant;
    // the raindrops' phase function (sw.render.rainbow) and the towns' light rising off the ground (sw.skyglow; setGlow)
    bowTex, glowTex: Variant;
    // the glow map's centre (planet frame, on the sea-level sphere), or null
    glow: Variant;
    // the ground's height under the camera (m), set by the caller for the glow
    glowGround: Float;
    lAmb, lShadow, lMarch, lTemporal, lComposite, baseEntries: Variant;
    pAmb, pShadow, pMarch, pTemporal, pComposite: Variant;
    gAmb, gShadow, gMarch, gTemporal, gComposite, groupsFor: Variant;
    // opts.scale: march resolution as a share of the screen (0.5 = half width and height)
    // opts.maxHeight: cap on the march target's height in pixels (high-DPI screens), default 540
    // opts.quality: step-size scale (1 = Rust default, 200 steps max; higher = faster, coarser)
    // opts.shadows
    constructor Create(renderer: TRenderer; aweather: TWeather; opts: Variant);
    // JS destroy (TObject.Destroy is taken)
    procedure destroyGpu;
    procedure resize(w, h: Integer); override;
    procedure _groups(dist: Variant);
    // A new city-light map (sw.skyglow glowTexels, N x N RGBA16F as Uint16) centred on c (planet frame, sea level), or null.
    procedure setGlow(px, c: Variant);
    // How far the town lights are on (frame.rs): from dusk, smoothly.
    function _glowOn(f: Variant): Float;
    procedure prepare(f: Variant); override;
    // The storm cells (weather.cells, sw.storm), their bounds and the lit flashes into the uniforms.
    procedure _storms(uu, f: Variant; const cam: TVec; base: Float);
    procedure post(enc, f, targets: Variant); override;
  end;

implementation

const
  SM_RES = 384;          // cloud shadow map texels
  SM_EXT = 24000;        // its half extent (m)
  WX_OFFSET = 176;       // byte offset of Globals.wx
  // CloudU (clouds_wgsl): 13 vec4 + mat4, then storm (4), sfx (4), cells
  // (2 x MAX_STORMS vec4), bounds (MAX_STORMS vec4), flash (2 x MAX_FLASHES vec4)
  U_BASE = 52;

// ... then the rain deck (4 vec4, weather deckGlobals)
function U_NIMBO: Integer; begin result := U_BASE + 8 + 4 * (2 * MAX_STORMS + MAX_STORMS + 2 * MAX_FLASHES); end;
// ... then the city light (3 vec4, sw.skyglow)
function U_GLOW: Integer; begin result := U_NIMBO + 16; end;
function U_FLOATS: Integer; begin result := U_GLOW + 12; end;

// sw.geo R (inside TCloudLayer the field r hides it)
function EARTH_R: Float; begin result := R; end;

function perfNow: Float;
begin
  asm @result = performance.now(); end;
end;

function numOr(v: Variant; d: Float): Float;
begin
  if IsNullish(v) then result := d else result := JNum(v);
end;

constructor TCloudLayer.Create(renderer: TRenderer; aweather: TWeather; opts: Variant);
begin
  if not Truthy(opts) then opts := NewObj;
  r := renderer;
  weather := aweather;
  &label := 'Wolken';
  hasPrepare := true;
  hasResize := true;
  hasPost := true;
  scaleK := numOr(opts.scale, 0.5);
  maxHeight := numOr(opts.maxHeight, 540);
  quality := numOr(opts.quality, 1.4);
  enabled := true;
  if IsNullish(opts.shadows) then shadows := true else shadows := Truthy(opts.shadows);
  frame := 0;
  prevVP := [];
  prevCam := [];
  flip := 0;
  histOk := false;
  size := [0, 0];
  u := F32(U_FLOATS);
  active := false;
  _warned := false;
  _for := '';
  _t := 0;
  flashData := JNull;
  cur := JNull;
  cdist := JNull;
  hist := JNull;

  var d := renderer.device;
  ubuf := d.createBuffer(BufferDesc(U_FLOATS * 4, BU_UNIFORM or BU_COPY_DST));
  &repeat := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'repeat', 'addressModeV', 'repeat', 'addressModeW', 'repeat']));
  clampS := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge']));

  // ---- 3D noise: the renderer's (shared with the aircraft's surface relief)
  var noiseView := renderer.noiseView;

  // ---- small targets
  ambTex := d.createTexture(O(['size', Arr([1, 1]), 'format', 'rgba16float', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  smTex := d.createTexture(O(['size', Arr([SM_RES, SM_RES]), 'format', 'rgba16float', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  // the raindrops' phase function (sw.render.rainbow), read with textureLoad
  bowTex := d.createTexture(O(['size', Arr([LUT_W, 2]), 'format', 'rgba32float', 'usage', TU_TEXTURE_BINDING or TU_COPY_DST]));
  d.queue.writeTexture(O(['texture', bowTex]), rainbowLUT, O(['bytesPerRow', LUT_W * 16]), Arr([LUT_W, 2]));
  // the towns' light rising off the ground (sw.skyglow; setGlow)
  glowTex := d.createTexture(O(['size', Arr([GLOW_N, GLOW_N]), 'format', 'rgba16float', 'usage', TU_TEXTURE_BINDING or TU_COPY_DST, 'label', 'city light']));
  glow := JNull;
  glowGround := 0;

  // ---- layouts
  var F := SS_FRAGMENT;
  var base := Arr([
    O(['binding', 0, 'visibility', F, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 1, 'visibility', F, 'texture', O(['sampleType', 'float', 'viewDimension', '3d'])]),
    O(['binding', 2, 'visibility', F, 'sampler', NewObj])]);
  var tex := function (b: Integer; typ: String = 'unfilterable-float'): Variant
    begin
      result := O(['binding', b, 'visibility', F, 'texture', O(['sampleType', typ])]);
    end;
  var smp := lambda (b: Integer): Variant => O(['binding', b, 'visibility', F, 'sampler', NewObj]);
  var mk := lambda (entries: Variant): Variant => d.createBindGroupLayout(O(['entries', base.concat(entries)]));
  lAmb := mk(NewArr);
  lShadow := mk(NewArr);
  lMarch := mk(Arr([tex(3), tex(4), tex(5), tex(6, 'float'), smp(7)]));
  lTemporal := mk(Arr([tex(3), tex(4), tex(5, 'float'), smp(6)]));
  lComposite := mk(Arr([tex(3), tex(4), tex(5), tex(6, 'float'), smp(7)]));
  baseEntries := Arr([
    BindBuffer(0, ubuf),
    O(['binding', 1, 'resource', noiseView]),
    O(['binding', 2, 'resource', &repeat])]);

  var pipe := function (lbl, code: String; layout, targets: Variant): Variant
    begin
      var m := d.createShaderModule(ShaderDesc(code, lbl));
      result := d.createRenderPipeline(O([
        'label', lbl,
        'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([renderer.globalsLayout, layout])])),
        'vertex', O(['module', m, 'entryPoint', 'vs']),
        'fragment', O(['module', m, 'entryPoint', 'fs', 'targets', targets])]));
    end;
  pAmb := pipe('cloud sky light', AMB, lAmb, Arr([O(['format', 'rgba16float'])]));
  pShadow := pipe('cloud shadow', SHADOW, lShadow, Arr([O(['format', 'rgba16float'])]));
  pMarch := pipe('cloud march', MARCH, lMarch, Arr([O(['format', 'rgba16float']), O(['format', 'rg16float'])]));
  pTemporal := pipe('cloud temporal', TEMPORAL, lTemporal, Arr([O(['format', 'rgba16float'])]));
  pComposite := pipe('cloud composite', COMPOSITE, lComposite, Arr([O([
    'format', HDR,
    'blend', O([
      'color', O(['srcFactor', 'one', 'dstFactor', 'src-alpha', 'operation', 'add']),
      'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])])])]));

  gAmb := d.createBindGroup(O(['layout', lAmb, 'entries', baseEntries]));
  gShadow := d.createBindGroup(O(['layout', lShadow, 'entries', baseEntries]));
  groupsFor := JNull;
end;

procedure TCloudLayer.destroyGpu;
begin
  var ts := Arr([ambTex, smTex, bowTex, glowTex, cur, cdist]);
  if Truthy(hist) then ts := ts.concat(hist);
  for var i := 0 to ArrLen(ts) - 1 do
    if Truthy(ts[i]) then ts[i].destroy();
  ubuf.destroy();
end;

procedure TCloudLayer.resize(w, h: Integer);
begin
  var k := Min(scaleK, maxHeight / Max(h, 1));
  var cw := Max(1, Ceil(w * k));
  var ch := Max(1, Ceil(h * k));
  if (cw = size[0]) and (ch = size[1]) then exit;
  size := [cw, ch];
  var ts := Arr([cur, cdist]);
  if Truthy(hist) then ts := ts.concat(hist);
  for var i := 0 to ArrLen(ts) - 1 do
    if Truthy(ts[i]) then ts[i].destroy();
  var d := r.device;
  var us := TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING;
  cur := d.createTexture(O(['size', Arr([cw, ch]), 'format', 'rgba16float', 'usage', us]));
  cdist := d.createTexture(O(['size', Arr([cw, ch]), 'format', 'rg16float', 'usage', us]));
  hist := NewArr;
  for var i := 0 to 1 do hist.push(d.createTexture(O(['size', Arr([cw, ch]), 'format', 'rgba16float', 'usage', us])));
  histOk := false;
  groupsFor := JNull;
end;

procedure TCloudLayer._groups(dist: Variant);
begin
  if SameValue(groupsFor, dist) then exit;
  var d := r.device;
  var be := baseEntries;
  var dv := dist.createView();
  gMarch := d.createBindGroup(O(['layout', lMarch, 'entries', be.concat(Arr([O(['binding', 3, 'resource', dv]), O(['binding', 4, 'resource', ambTex.createView()]),
    O(['binding', 5, 'resource', bowTex.createView()]), O(['binding', 6, 'resource', glowTex.createView()]), O(['binding', 7, 'resource', clampS])]))]));
  gTemporal := NewArr;
  for var i := 0 to 1 do
    gTemporal.push(d.createBindGroup(O([
      'layout', lTemporal,
      'entries', be.concat(Arr([O(['binding', 3, 'resource', cur.createView()]), O(['binding', 4, 'resource', cdist.createView()]),
        O(['binding', 5, 'resource', hist[1 - i].createView()]), O(['binding', 6, 'resource', clampS])]))])));
  gComposite := NewArr;
  for var i := 0 to 1 do
    gComposite.push(d.createBindGroup(O([
      'layout', lComposite,
      'entries', be.concat(Arr([O(['binding', 3, 'resource', hist[i].createView()]), O(['binding', 4, 'resource', cdist.createView()]),
        O(['binding', 5, 'resource', dv]), O(['binding', 6, 'resource', smTex.createView()]), O(['binding', 7, 'resource', clampS])]))])));
  groupsFor := dist;
end;

procedure TCloudLayer.setGlow(px, c: Variant);
begin
  if not Truthy(px) then
  begin
    glow := JNull;
    exit;
  end;
  r.device.queue.writeTexture(O(['texture', glowTex]), px, O(['bytesPerRow', GLOW_N * 8]), Arr([GLOW_N, GLOW_N]));
  glow := c;
end;

function TCloudLayer._glowOn(f: Variant): Float;
begin
  if not Truthy(glow) then exit(0);
  var up := normalize(TVec(f.cam));
  var x := 1 - Min(Max((dot(up, TVec(f.sun)) + 0.2) / 0.25, 0), 1);
  result := x * x * (3 - 2 * x);
end;

procedure TCloudLayer.prepare(f: Variant);
begin
  var w := weather;
  var d := r.device;
  var base := w.base; var top := w.base + w.depth;
  var glowOn: Float := 0;
  if enabled then glowOn := _glowOn(f);
  // (at night the pass also draws the haze lit by the towns, clouds or not)
  active := enabled and ((w.clouds > 0.001) or (w.alto > 0.001) or (glowOn > 0));
  // Globals.wx (COMMON): haze, cover, base, top
  if JNum(r.globals.size) >= WX_OFFSET + 16 then
  begin
    var cover: Float := 0;
    if active then cover := w.clouds;
    var tp := base;
    if active then tp := top;
    d.queue.writeBuffer(r.globals, WX_OFFSET, F32(Arr([w.haze, cover, base, tp])));
  end
  else if not _warned then
  begin
    _warned := true;
    ConsoleWarn('CloudLayer: renderer Globals buffer too small for the weather fields (GLOBALS_SIZE must be 192)');
  end;
  if not active then
  begin
    histOk := false;
    exit;
  end;
  var key := IntToStr(r.size[0]) + 'x' + IntToStr(r.size[1]) + 'x' + JStr(scaleK) + 'x' + JStr(maxHeight);
  if (size[0] = 0) or (_for <> key) then
  begin
    _for := key;
    resize(r.size[0], r.size[1]);
  end;
  var uu := u;
  var cam := TVec(f.cam);
  uu.set(Arr([w.clouds, base, w.depth, w.storms]), 0);
  uu.set(Arr([w.cloudOff[0], w.cloudOff[1], w.cloudOff[2], quality]), 4);
  // a jump (teleport, camera switch) invalidates the history
  var delta: TVec := [0.0, 0.0, 0.0];
  var valid := 0;
  if (prevCam.Length > 0) and (prevVP.Length > 0) and histOk then
  begin
    delta := sw.math.sub(cam, prevCam);
    if vlength(delta) < 500 then valid := 1;
  end;
  uu.set(Arr([w.alto, w.altoHeight, frame mod 1024, valid]), 8);
  var wd := w.steady(cam, 2000);
  var wl := vlength(wd);
  var en := enu(cam);
  var e := en[0]; var up := en[2];
  if wl > 0.1 then uu.set(scale(wd, 1 / wl), 12) else uu.set(e, 12);
  if prevVP.Length > 0 then uu.set(prevVP, 16) else uu.set(f.viewProj, 16);
  uu.set(delta, 32);
  // shadow map: centred where the sun's rays through the cloud base land
  // on the ground round the camera (shifted towards the sun when it is low)
  var sun := TVec(f.sun);
  var mu := dot(sun, up);
  var centre := normalize(cam);
  if mu > 0.02 then
  begin
    var sh := sw.math.sub(sun, scale(up, mu));
    var shLen := vlength(sh);
    if shLen > 1e-6 then
    begin
      var shift := Min((base / mu) * shLen, SM_EXT * 0.6);
      centre := normalize(add(scale(centre, EARTH_R + base), scale(sh, shift / shLen)));
    end;
  end;
  var c := scale(centre, EARTH_R + base);
  var ax := normalize(cross([0.0, 0.0, 1.0], centre));
  if not isFiniteF(ax[0]) then ax := [1.0, 0.0, 0.0];
  var ay := cross(centre, ax);
  uu.set(Arr([c[0], c[1], c[2], SM_EXT]), 36);
  uu.set(Arr([ax[0], ax[1], ax[2], 0]), 40);
  var shOn := 0;
  if shadows and (w.clouds > 0.001) and (mu > 0.02) then shOn := 1;
  uu.set(Arr([ay[0], ay[1], ay[2], shOn]), 44);
  uu.set(Arr([size[0], size[1], r.size[0], r.size[1]]), 48);
  _storms(uu, f, cam, base);
  uu.set(w.deckGlobals, U_NIMBO);
  if glowOn > 0 then
  begin
    var g := TVec(glow);
    var gen := enu(g);
    var ge := gen[0]; var gn := gen[1];
    uu.set(Arr([g[0] - cam[0], g[1] - cam[1], g[2] - cam[2], GLOW_N * GLOW_CELL * 0.5]), U_GLOW);
    uu.set(Arr([ge[0], ge[1], ge[2], glowGround]), U_GLOW + 4);
    uu.set(Arr([gn[0], gn[1], gn[2], glowOn]), U_GLOW + 8);
  end
  else uu.fill(0, U_GLOW, U_GLOW + 12);
  d.queue.writeBuffer(ubuf, 0, uu);
  var vp: TVec := [];
  for var i := 0 to ArrLen(f.viewProj) - 1 do vp.Add(JNum(f.viewProj[i]));
  prevVP := vp;
  prevCam := [cam[0], cam[1], cam[2]];
  frame := frame + 1;
end;

procedure TCloudLayer._storms(uu, f: Variant; const cam: TVec; base: Float);
begin
  var w := weather;
  var cells: TVecArray := [];
  for var i := 0 to Min(w.cells.Length, MAX_STORMS) - 1 do cells.Add(w.cells[i]);
  var o := U_BASE;
  var WW: TVec;
  if cells.Length > 0 then WW := downwind(w, cam) else WW := [0.0, 0.0, 1.0];
  uu.fill(0, o);
  uu.set(Arr([WW[0], WW[1], WW[2], cells.Length]), o);
  var now := perfNow;
  var dt: Float;
  if _t <> 0 then dt := Min((now - _t) / 1000, 0.1) else dt := RT(1) / 60;
  _t := now;
  if not Truthy(flashData) then flashData := F32(8 * MAX_FLASHES);
  var fl := flashData;
  var nf := 0;
  if (cells.Length > 0) and Assigned(w.lightning) then nf := w.lightning.globals(cam, dt, fl);
  var top: Float := 0;
  for var i := 0 to cells.Length - 1 do
  begin
    var cc := cells[i];
    uu.set(cc, o + 8 + 8 * i);
    // (bound gives a horizontal circle on the ground: a sphere round it up to the top)
    var b := bound(cc, w.cloudOff, WW, base);
    var h := Max(cc[5] + cc[6] + 1500, base);
    var bup := normalize(b);
    var extra: Float := 0;
    if cc[7] >= 1 then extra := Floor(cc[7]) * 500;
    uu.set(Arr([b[0] + bup[0] * h * 0.5, b[1] + bup[1] * h * 0.5, b[2] + bup[2] * h * 0.5, Hypot2(b[3] + extra, h * 0.5)]), o + 8 + 8 * MAX_STORMS + 4 * i);
    top := Max(top, cc[5]);
  end;
  var shd: Float := 0;
  if cells.Length > 0 then shd := shade(w, cam);
  // (w: the freezing level, for the rainbows: snow makes none)
  var fz := w.freezingLevel;
  if not IsFiniteJS(fz) then fz := 1e6;
  uu.set(Arr([shd, top, nf, fz]), o + 4);
  if nf > 0 then uu.set(fl.subarray(0, 8 * nf), o + 8 + 12 * MAX_STORMS);
end;

procedure TCloudLayer.post(enc, f, targets: Variant);
begin
  if not active then exit;
  var hdrT := targets.hdr; var distT := targets.dist;
  _groups(distT);
  var g0 := r.globalsGroup;
  var run := procedure (pipe, group, view, extraView: Variant)
    begin
      var atts := Arr([O(['view', view, 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', Arr([0, 0, 0, 1])])]);
      if Truthy(extraView) then atts.push(O(['view', extraView, 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', Arr([0, 0, 0, 0])]));
      var p := enc.beginRenderPass(O(['colorAttachments', atts]));
      p.setPipeline(pipe);
      p.setBindGroup(0, g0);
      p.setBindGroup(1, group);
      p.draw(3);
      p.&end();
    end;
  run(pAmb, gAmb, ambTex.createView(), JNull);
  if shadows then run(pShadow, gShadow, smTex.createView(), JNull);
  run(pMarch, gMarch, cur.createView(), cdist.createView());
  var i := flip;
  run(pTemporal, gTemporal[i], hist[i].createView(), JNull);
  var p := enc.beginRenderPass(O(['colorAttachments', Arr([O(['view', hdrT.createView(), 'loadOp', 'load', 'storeOp', 'store'])])]));
  p.setPipeline(pComposite);
  p.setBindGroup(0, g0);
  p.setBindGroup(1, gComposite[i]);
  p.draw(3);
  p.&end();
  flip := 1 - i;
  histOk := true;
end;

end.
