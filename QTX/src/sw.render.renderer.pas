unit sw.render.renderer;

// 1:1 port of NativeJS/src/render/renderer.js
// WebGPU renderer for the web port: HDR forward pass (4x MSAA, reverse-Z
// depth) of sky, terrain tiles and the aircraft, then an ACES tonemap to the
// canvas. Everything is drawn camera-relative: positions are float64 on the
// CPU and only the difference to the camera reaches the GPU as float32.
//
// GPU objects and descriptors are JS objects (Variant, sw.webgpu); the frame
// `f`, the uploaded tiles' handles and the aircraft's draw list too. Render
// layers are TRenderLayer subclasses: JS checks `if (l.drawOpaque)`, here the
// layer says what it has (hasDrawOpaque ...), so the renderer does the same
// extra work (the globals group rebound) only for layers that draw.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.webgpu, sw.render.shaders, sw.render.clouds_wgsl,
  sw.render.instruments, sw.water.ocean, sw.snowmap, sw.terrain.tilebuild, sw.airframe, sw.damage, sw.render.bloom;

const
  HDR = 'rgba16float';
  // distance to the surface in km (main pass target 1, read by the cloud pass)
  DIST = 'r16float';
  DEPTH = 'depth32float';
  // the shadow map's depth format
  SHADOW_FORMAT = 'depth32float';

type
  // A render layer (clouds, buildings, trees ...): what it has, and the calls.
  // Main-pass pipelines use layout group 0 = renderer.globalsLayout, targets
  // MAIN_TARGETS, depth {DEPTH, compare 'greater'}, multisample MSAA.
  TRenderLayer = class
  public
    &label: String;
    hasPrepare, hasResize, hasDrawOpaque, hasDrawTransparent, hasPost, hasDrawShadow, hasEncode: Boolean;
    // before encoding (uploads)
    procedure prepare(f: Variant); virtual;
    // work on the GPU before anything is drawn (the canopy's drops)
    procedure encode(enc, f: Variant); virtual;
    // after the targets change size
    procedure resize(w, h: Integer); virtual;
    // in the main pass, after terrain
    procedure drawOpaque(pass, f: Variant); virtual;
    // in the main pass, last
    procedure drawTransparent(pass, f: Variant); virtual;
    // after the main pass resolved, before the tonemap: targets {hdr, dist}
    procedure post(enc, f, targets: Variant); virtual;
    // into shadow cascade c
    procedure drawShadow(pass: Variant; c: Integer; f: Variant); virtual;
  end;
  TRenderLayers = array of TRenderLayer;

  // What the renderer reads of the canopy weather system (sw.canopy.system; it is a layer too).
  TCanopyBase = class(TRenderLayer)
  public
    // its water map's view (the glass shader's binding 12)
    mapView: Variant;
    // The glass shader's P.canopy: film, refraction this frame, on (4 floats).
    function planeVec(inside: Boolean): TVec; virtual; abstract;
    // whether the drops bend the view this frame
    function refractNow(inside: Boolean): Boolean; virtual; abstract;
  end;

  TInterleaveFn = function(mesh: TMesh): Variant;

  TRenderer = class
  public
    canvas, device, ctx: Variant;
    format: String;
    size: TIntArray;
    exposure: Float;
    // share of the display's pixels drawn (the browser scales the picture up)
    scale: Float;
    // timings for the performance overlay (ms): {layers: {}, encode, gpu, frame}
    perf: Variant;
    perfFrame: Integer;
    perfWait: Boolean;
    adapterInfo: String;
    layers: TRenderLayers;
    globals, lut, globalsLayout, lutView, lutSamp, shadowSamp, shadowDummy: Variant;
    shadowGlobals, shadowGroups: Variant;
    shadowSize: Integer;
    shadowTex, shadowViews: Variant;
    shadowsOn: Boolean;
    globalsGroup, lutGroup, lutPipe, sampler: Variant;
    skyLut, skyLutPipe, skyTexGroup, skyPipe: Variant;
    tileLayout: Variant;
    maxTileSlots: Integer;
    tileU, tileUData: Variant;
    terrainWLayout, terrainW, terrainWData, snowTex: Variant;
    // {c, weight} or null
    snowMap: Variant;
    // what the terrain shader is told each frame besides the camera (main sets it): {snow, nightLights, wet, waves}
    ground: Variant;
    ocean: TOceanGpu;
    oceanG: Variant;
    terrainWGroup, terrainPipe: Variant;
    tileIndexCount: Integer;
    tileIndex, grey, noMask, noLight: Variant;
    noise, noiseView, &repeat: Variant;
    planeLayout, dispTex, dispView, dispBlank, dispSamp, paintView, noPaintView, paintSamp: Variant;
    font: Variant;
    plMod, plLayout, plVertex: Variant;
    planePipes: Variant;
    planeUniform: Variant;
    // {dispGroup, vbuf, ibuf, poses, tears, group, draws, n, poseData, tearData, debris, torn, deb} or null
    plane: Variant;
    planeData, planeDataU: Variant;
    postLayout, postPipe, postUniform, postGroup: Variant;
    hdrMs, hdr, depth, distMs, dist: Variant;
    pendingSize: Variant;
    // set by main: the paint scheme (Float32Array), surface detail, type, engines, the 747's title
    livery: Variant;
    // no water on the canopy: dry texels (rg16float); the canopy weather system (setCanopy) or nil
    dryView: Variant;
    canopy: TCanopyBase;
    // the drops' refraction (shaders fs_refract): its layout, sampler, the frame copy and group
    refrLayout, clampSamp, hdrCopy, refrGroup, refrDist: Variant;
    // the A350's display atlas (made when first flown) or null
    disp350: Variant;
    bloom: TBloom;
    // false turns the bloom off (main sets it; undefined = on)
    bloomOn: Variant;
    // the texture behind the last setPlanePaint (main a350Paint)
    lastPaintTex: Variant;
    planeDetail: Boolean;
    planeKind: Variant;
    planeEngine: Variant;
    planeTitle: Variant;
    // JS `Renderer.create`: a promise of the renderer (navigator.gpu, an adapter, a device)
    class function createAsync(acanvas: Variant): Variant;
    constructor Create(acanvas, adevice: Variant);
    procedure resize;
    function aspect: Float;
    // A new real snow cover map (sw.snowmap buildMap) centred on c, counting `weight`; null clears it.
    procedure setSnowMap(px: Variant; const c: TVec; weight: Float);
    // upload a built tile (worker output); returns its GPU handle (a JS object)
    function uploadTile(t: Variant): Variant;
    procedure destroyTile(g: Variant);
    // The paint pictures of the aircraft (a promise of the view): an image of `layers` views side by side.
    function setPlanePaint(bitmap: Variant; layers: Integer): Variant;
    // An imported FlightGear model's textures (a promise of the view).
    function setPlaneTextures(images: Variant; size: Integer): Variant;
    // group 0 for the main pass
    procedure makeGlobalsGroup;
    // The sun's shadows: size of each cascade's map (texels; 0 = off).
    procedure setShadows(asize: Integer);
    // A depth-only pipeline drawing into the shadow map.
    function shadowPipeline(const lbl: String; layout, vertex: Variant; cull: String = 'none'): Variant;
    // The cascades for this frame: {vps: [Float32Array x3], texels: [3]}
    function cascades(const cam, dir, sun: TVec): Variant;
    // One pair of pipelines per aircraft type (shaders `override KIND`), made when first drawn.
    function planePipesFor(kind: Integer): Variant;
    // the canopy's drops bending the view (after the main pass; made when first needed)
    function refractPipeFor(kind: Integer): Variant;
    // the display atlas the aircraft being drawn is given (its kind: planeKind)
    function dispFor: Variant;
    procedure setPlaneModel(model: TModel; interleave: TInterleaveFn);
    // The aircraft's bind groups: {group, dispGroup} (the drawing one, and the one without the display atlas).
    function planeGroups(poses, tears: Variant): Variant;
    // Draw the aircraft on the GPU with these paint pictures from now on (a scheme picked in flight).
    procedure setPaint(view: Variant);
    // The canopy weather system: its water map goes to the glass shader. nil: none.
    procedure setCanopy(sys: TCanopyBase);
    // The drops' refraction (shaders fs_refract): over the glass, from a copy of the frame so far.
    procedure drawCanopyRefraction(enc, f: Variant);
    // draw a frame (see the JS for f)
    procedure render(f: Variant);
  end;

// samples per pixel in the main pass (4 or 1); set with setMsaa before the renderer and the layers are made
function MSAA: Integer;
procedure setMsaa(n: Variant);
// colour targets every main-pass pipeline must declare (layers too)
function MAIN_TARGETS: Variant;

implementation

const
  // How many broken-away parts (pieces) the aircraft pass draws at most.
  MAX_DEBRIS = 192;
  NOISE_N = 128;
  // render targets never exceed this many pixels (about 2560x1600)
  MAX_PIXELS = 2560 * 1600;
  // a new canvas size must hold this long before the targets are rebuilt
  RESIZE_SETTLE_MS = 250;
  // floats (then 4: the title, u32; 12: the dent; 4: the canopy's water; 56: the A350's displays)
  PLANE_UNIFORM = 16 + 4 + 24 + 32 + 4 + 8 + 4 + 8 + 4 + 12 + 4 + 56;
  // two mat4 + four vec4 + spot[3] + shadow_vp[3] + csm + season + moon
  GLOBALS_SIZE = 16 * 4 * 2 + 16 * 4 + 16 * 3 + 16 * 4 * 3 + 16 + 16 + 16;

var
  FMSAA: Integer = 4;

function MSAA: Integer; begin result := FMSAA; end;

// HDR, DIST, DEPTH (inside TRenderer the fields hdr, dist, depth hide them)
function HDR_FMT: String; begin result := HDR; end;
function DIST_FMT: String; begin result := DIST; end;
function DEPTH_FMT: String; begin result := DEPTH; end;
// the plane shader (inside TRenderer the field plane hides PLANE)
function PLANE_WGSL: String; begin result := PLANE; end;


procedure setMsaa(n: Variant);
begin
  if JNum(n) = 1 then FMSAA := 1 else FMSAA := 4;
end;

function MAIN_TARGETS: Variant;
begin
  result := Arr([O(['format', HDR]), O(['format', DIST])]);
end;

// [far (m)] of each shadow cascade
function CASCADE_FAR: TFloatArray; begin result := [70.0, 450.0, 2600.0]; end;

// inverse of a rigid column-major 4x4 (rotation and translation)
function rigidInverse(const m: TFloatArray): TFloatArray;
begin
  var t: TFloatArray := [m[12], m[13], m[14]];
  var o: TFloatArray := [m[0], m[4], m[8], 0, m[1], m[5], m[9], 0, m[2], m[6], m[10], 0, 0, 0, 0, 1];
  o[12] := -(o[0] * t[0] + o[4] * t[1] + o[8] * t[2]);
  o[13] := -(o[1] * t[0] + o[5] * t[1] + o[9] * t[2]);
  o[14] := -(o[2] * t[0] + o[6] * t[1] + o[10] * t[2]);
  result := o;
end;

function m4Mul(const a, b: TFloatArray): TFloatArray;
begin
  result := [];
  result.SetLength(16);
  for var c := 0 to 3 do
    for var r := 0 to 3 do
      result[c * 4 + r] := a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
end;

function toFloats(v: Variant): TFloatArray;
begin
  result := [];
  for var i := 0 to ArrLen(v) - 1 do result.Add(JNum(v[i]));
end;

{ TRenderLayer }

procedure TRenderLayer.prepare(f: Variant); begin end;
procedure TRenderLayer.encode(enc, f: Variant); begin end;
procedure TRenderLayer.resize(w, h: Integer); begin end;
procedure TRenderLayer.drawOpaque(pass, f: Variant); begin end;
procedure TRenderLayer.drawTransparent(pass, f: Variant); begin end;
procedure TRenderLayer.post(enc, f, targets: Variant); begin end;
procedure TRenderLayer.drawShadow(pass: Variant; c: Integer; f: Variant); begin end;

{ TRenderer }

function vf: Integer; begin result := SS_VERTEX or SS_FRAGMENT; end;

function linearClamp: Variant;
begin
  result := O(['magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge']);
end;

function asRenderer(v: Variant): TRenderer;
begin
  asm @result = @v; end;
end;

class function TRenderer.createAsync(acanvas: Variant): Variant;
begin
  var gpu := NavGpu;
  if not Truthy(gpu) then
  begin
    asm @result = Promise.reject(new Error('WebGPU is not available in this browser.')); end;
    exit;
  end;
  var adapter: Variant;
  result := gpu.requestAdapter(O(['powerPreference', 'high-performance'])).then(function (a: Variant): Variant
    begin
      if not Truthy(a) then JSThrow('No WebGPU adapter found.');
      adapter := a;
      result := a.requestDevice();
    end).then(function (device: Variant): Variant
    begin
      var r := TRenderer.Create(acanvas, device);
      var info := '';
      if Truthy(adapter.info) then
      begin
        var ai := adapter.info;
        info := JStr(OrElse(ai.vendor, '')) + ' ' + JStr(OrElse(ai.architecture, '')) + ' ' + JStr(OrElse(ai.description, ''));
        info := info.Trim;
      end;
      r.adapterInfo := info;
      asm @result = @r; end;
    end);
end;

constructor TRenderer.Create(acanvas, adevice: Variant);
begin
  canvas := acanvas;
  device := adevice;
  ctx := acanvas.getContext('webgpu');
  format := JStr(NavGpu.getPreferredCanvasFormat());
  ctx.configure(O(['device', adevice, 'format', format, 'alphaMode', 'opaque']));
  size := [0, 0];
  exposure := 0.35;
  scale := 1;
  perf := O(['layers', NewObj, 'encode', 0, 'gpu', 0, 'frame', 0]);
  perfFrame := 0;
  layers := [];
  snowMap := JNull;
  plane := JNull;
  pendingSize := JNull;
  planeKind := JNull;

  var d := adevice;
  globals := d.createBuffer(BufferDesc(GLOBALS_SIZE, BU_UNIFORM or BU_COPY_DST));
  // the sun's transmittance table (shaders TRANS_LUT), filled each frame before the main pass
  lut := d.createTexture(O(['label', 'transmittance', 'size', Arr([128, 64]), 'format', 'rgba16float', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  var lSamp := d.createSampler(linearClamp);
  globalsLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', vf, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 1, 'visibility', vf, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 2, 'visibility', vf, 'sampler', NewObj]),
    // the sun's shadow cascades (shaders shadow_at)
    O(['binding', 3, 'visibility', vf, 'texture', O(['sampleType', 'depth', 'viewDimension', '2d-array'])]),
    O(['binding', 4, 'visibility', vf, 'sampler', O(['type', 'comparison'])])])]));
  lutView := lut.createView();
  lutSamp := lSamp;
  shadowSamp := d.createSampler(O(['compare', 'less', 'magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge']));
  // (a stand-in while shadows are off, and for the passes that draw into the real one)
  shadowDummy := d.createTexture(O(['size', Arr([1, 1, 3]), 'format', SHADOW_FORMAT, 'usage', TU_TEXTURE_BINDING or TU_RENDER_ATTACHMENT, 'label', 'no shadow']));
  // per cascade: the globals with the light's view in place of the camera's, for the casters
  shadowGlobals := NewArr;
  for var i := 0 to 2 do shadowGlobals.push(d.createBuffer(BufferDesc(GLOBALS_SIZE, BU_UNIFORM or BU_COPY_DST)));
  var dummyView := shadowDummy.createView(O(['dimension', '2d-array']));
  shadowGroups := NewArr;
  for var i := 0 to 2 do
    shadowGroups.push(d.createBindGroup(O(['layout', globalsLayout, 'entries', Arr([
      BindBuffer(0, shadowGlobals[i]), BindRes(1, lutView), BindRes(2, lSamp), BindRes(3, dummyView), BindRes(4, shadowSamp)])])));
  shadowSize := 0;
  shadowTex := JNull;
  shadowViews := JNull;
  makeGlobalsGroup;
  var lutLayout := d.createBindGroupLayout(O(['entries', Arr([O(['binding', 0, 'visibility', vf, 'buffer', O(['type', 'uniform'])])])]));
  lutGroup := d.createBindGroup(O(['layout', lutLayout, 'entries', Arr([BindBuffer(0, globals)])]));
  var lutMod := d.createShaderModule(ShaderDesc(TRANS_LUT, 'transmittance'));
  lutPipe := d.createRenderPipeline(O([
    'label', 'transmittance',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([lutLayout])])),
    'vertex', O(['module', lutMod, 'entryPoint', 'vs']),
    'fragment', O(['module', lutMod, 'entryPoint', 'fs', 'targets', Arr([O(['format', 'rgba16float'])])])]));
  sampler := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'mipmapFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge', 'maxAnisotropy', 8]));

  var ms := O(['count', MSAA]);
  var depthOpaque := O(['format', DEPTH_FMT, 'depthWriteEnabled', true, 'depthCompare', 'greater']);

  // ---- sky
  // the sky's light per direction, a small table each frame (shaders SKY_LUT)
  skyLut := d.createTexture(O(['label', 'sky view', 'size', Arr([256, 128]), 'format', 'rgba16float', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  var skyLutMod := d.createShaderModule(ShaderDesc(SKY_LUT, 'sky view'));
  skyLutPipe := d.createRenderPipeline(O([
    'label', 'sky view',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([globalsLayout])])),
    'vertex', O(['module', skyLutMod, 'entryPoint', 'vs']),
    'fragment', O(['module', skyLutMod, 'entryPoint', 'fs', 'targets', Arr([O(['format', 'rgba16float'])])])]));
  var skyTexLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'sampler', NewObj])])]));
  skyTexGroup := d.createBindGroup(O(['layout', skyTexLayout, 'entries', Arr([
    BindRes(0, skyLut.createView()),
    // (wraps round the sun's side: u clamps at 0 and pi)
    BindRes(1, d.createSampler(linearClamp))])]));
  var skyMod := d.createShaderModule(ShaderDesc(SKY, 'sky'));
  skyPipe := d.createRenderPipeline(O([
    'label', 'sky',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([globalsLayout, skyTexLayout])])),
    'vertex', O(['module', skyMod, 'entryPoint', 'vs']),
    'fragment', O(['module', skyMod, 'entryPoint', 'fs', 'targets', MAIN_TARGETS]),
    'depthStencil', O(['format', DEPTH_FMT, 'depthWriteEnabled', false, 'depthCompare', 'always']),
    'multisample', ms]));

  // ---- terrain
  tileLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_VERTEX or SS_FRAGMENT, 'buffer', O(['type', 'uniform', 'hasDynamicOffset', true])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 2, 'visibility', SS_FRAGMENT, 'sampler', NewObj]),
    O(['binding', 3, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 4, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])])])]));
  // every drawn tile's offset and flags, one 256-byte slot each, written in one go a frame
  maxTileSlots := 1024;
  tileU := d.createBuffer(BufferDesc(maxTileSlots * 256, BU_UNIFORM or BU_COPY_DST));
  tileUData := F32(maxTileSlots * 64);
  // frame-wide terrain state: ocean waves, snow, night lights (shaders TW)
  terrainWLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float', 'viewDimension', '2d-array'])]),
    O(['binding', 2, 'visibility', SS_FRAGMENT, 'sampler', NewObj]),
    O(['binding', 3, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])])])]));
  terrainW := d.createBuffer(BufferDesc(10 * 16, BU_UNIFORM or BU_COPY_DST));
  terrainWData := F32(10 * 4);
  // today's real snow cover round the camera (sw.snowmap; setSnowMap)
  snowTex := d.createTexture(O(['size', Arr([SNOW_N, SNOW_N]), 'format', 'rg8unorm', 'usage', TU_TEXTURE_BINDING or TU_COPY_DST, 'label', 'snow cover']));
  ground := O(['snow', Arr([0, 0, 1, 0]), 'nightLights', 1, 'wet', 0, 'waves', true]);
  // (JS renderer.terrain = {ocean}: sw.terrain.world reads r.ocean itself)
  ocean := nil;
  try
    ocean := TOceanGpu.Create(d);
  except
    on e: Exception do ConsoleWarn('ocean: ' + e.Message);
  end;

  var oceanView: Variant;
  if Assigned(ocean) then oceanView := ocean.view
  else oceanView := d.createTexture(O(['size', Arr([1, 1, 6]), 'format', 'rgba16float', 'usage', TU_TEXTURE_BINDING])).createView(O(['dimension', '2d-array']));
  var rep := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'mipmapFilter', 'linear', 'addressModeU', 'repeat', 'addressModeV', 'repeat', 'maxAnisotropy', 8]));
  terrainWGroup := d.createBindGroup(O(['layout', terrainWLayout, 'entries', Arr([
    BindBuffer(0, terrainW), BindRes(1, oceanView), BindRes(2, rep), BindRes(3, snowTex.createView())])]));
  var terMod := d.createShaderModule(ShaderDesc(TERRAIN, 'terrain'));
  terrainPipe := d.createRenderPipeline(O([
    'label', 'terrain',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([globalsLayout, tileLayout, terrainWLayout])])),
    'vertex', O([
      'module', terMod,
      'entryPoint', 'vs',
      'buffers', Arr([O([
        'arrayStride', TV * 4,
        'attributes', Arr([
          O(['shaderLocation', 0, 'offset', 0, 'format', 'float32x3']),
          O(['shaderLocation', 1, 'offset', 12, 'format', 'float32x3']),
          O(['shaderLocation', 2, 'offset', 24, 'format', 'float32x2']),
          O(['shaderLocation', 3, 'offset', 32, 'format', 'float32']),
          O(['shaderLocation', 4, 'offset', 36, 'format', 'float32'])])])])]),
    'fragment', O(['module', terMod, 'entryPoint', 'fs', 'targets', MAIN_TARGETS]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'back', 'frontFace', 'ccw']),
    'depthStencil', depthOpaque,
    'multisample', ms]));
  var ix := tileIndices;
  tileIndexCount := ArrLen(ix);
  tileIndex := d.createBuffer(BufferDesc(Integer(ix.byteLength), BU_INDEX or BU_COPY_DST));
  d.queue.writeBuffer(tileIndex, 0, ix);
  // stand-in texture for tiles without imagery
  grey := d.createTexture(O(['size', Arr([1, 1]), 'format', 'rgba8unorm-srgb', 'usage', TU_TEXTURE_BINDING or TU_COPY_DST]));
  d.queue.writeTexture(O(['texture', grey]), U8(Arr([70, 78, 60, 255])), O(['bytesPerRow', 4]), Arr([1, 1]));
  // stand-ins for tiles without a mask or night lights
  noMask := d.createTexture(O(['size', Arr([1, 1]), 'format', 'rgba8unorm', 'usage', TU_TEXTURE_BINDING or TU_COPY_DST]));
  d.queue.writeTexture(O(['texture', noMask]), U8(Arr([0, 0, 0, 255])), O(['bytesPerRow', 4]), Arr([1, 1]));
  noLight := d.createTexture(O(['size', Arr([1, 1]), 'format', 'r8unorm', 'usage', TU_TEXTURE_BINDING or TU_COPY_DST]));
  d.queue.writeTexture(O(['texture', noLight]), U8(Arr([0])), O(['bytesPerRow', 1]), Arr([1, 1]));

  // ---- 3D noise, once (Rust noise3d.wgsl): the clouds' density and the aircraft's surface grain and wear
  noise := d.createTexture(O(['label', 'noise3d', 'size', Arr([NOISE_N, NOISE_N, NOISE_N]), 'dimension', '3d', 'format', 'rgba8unorm', 'usage', TU_STORAGE_BINDING or TU_TEXTURE_BINDING]));
  begin
    var m := d.createShaderModule(ShaderDesc(NOISE_WGSL, 'noise3d'));
    var p := d.createComputePipeline(O(['layout', 'auto', 'compute', O(['module', m, 'entryPoint', 'main'])]));
    var g := d.createBindGroup(O(['layout', p.getBindGroupLayout(0), 'entries', Arr([BindRes(0, noise.createView(O(['dimension', '3d'])))])]));
    var enc := d.createCommandEncoder();
    var cp := enc.beginComputePass();
    cp.setPipeline(p);
    cp.setBindGroup(0, g);
    cp.dispatchWorkgroups(NOISE_N div 4, NOISE_N div 4, NOISE_N div 4);
    cp.&end();
    d.queue.submit(Arr([enc.finish()]));
  end;
  noiseView := noise.createView(O(['dimension', '3d']));
  &repeat := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'repeat', 'addressModeV', 'repeat', 'addressModeW', 'repeat']));

  // ---- aircraft
  planeLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_VERTEX or SS_FRAGMENT, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 1, 'visibility', SS_VERTEX, 'buffer', O(['type', 'read-only-storage'])]),
    // (the noise also wrinkles a dent, in the vertex stage: shaders dent_skin)
    O(['binding', 2, 'visibility', SS_VERTEX or SS_FRAGMENT, 'texture', O(['sampleType', 'float', 'viewDimension', '3d'])]),
    O(['binding', 3, 'visibility', SS_VERTEX or SS_FRAGMENT, 'sampler', NewObj]),
    // the legend strings and the stroke font (instruments FONT_DATA)
    O(['binding', 4, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'read-only-storage'])]),
    O(['binding', 5, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'read-only-storage'])]),
    O(['binding', 6, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'read-only-storage'])]),
    // the 747's display atlas (shaders disp_lookup / fs_display)
    O(['binding', 7, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 8, 'visibility', SS_FRAGMENT, 'sampler', NewObj]),
    // the Hornet's paint pictures (pit18 hornet_paint; setPlanePaint)
    O(['binding', 9, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float', 'viewDimension', '2d-array'])]),
    O(['binding', 10, 'visibility', SS_FRAGMENT, 'sampler', NewObj]),
    // the breaks each pose slot is cut along (damage; shaders TearSlot)
    O(['binding', 11, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'read-only-storage'])]),
    // the water on the canopy (sw.canopy.system: its map, read by fs_glass and fs_refract)
    O(['binding', 12, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])])])]));
  // no water on the canopy: dry texels (rg16float)
  dryView := d.createTexture(O(['size', Arr([3, 1]), 'format', 'rg16float', 'usage', TU_TEXTURE_BINDING, 'label', 'dry canopy'])).createView();
  canopy := nil;
  // the drops' refraction (shaders fs_refract): the frame so far, the distance, a sampler
  refrLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'unfilterable-float'])]),
    O(['binding', 2, 'visibility', SS_FRAGMENT, 'sampler', NewObj])])]));
  clampSamp := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge']));
  hdrCopy := JNull;
  refrGroup := JNull;
  refrDist := JNull;
  // 4 x 4 tiles of 512 (shaders DISP_TILE); a stand-in for the pass that draws it
  dispTex := d.createTexture(O(['size', Arr([2048, 2048]), 'format', 'rgba16float', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING, 'label', 'displays']));
  dispView := dispTex.createView();
  dispBlank := d.createTexture(O(['size', Arr([1, 1]), 'format', 'rgba16float', 'usage', TU_TEXTURE_BINDING, 'label', 'no displays'])).createView();
  // The A350's six 3:2 display units want more texels than a 512 square tile:
  // 3072 x 2048, laid out by shaders region350 (made when first flown).
  disp350 := JNull;
  dispSamp := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear']));
  // no paint picture: one texel a layer
  paintView := d.createTexture(O(['size', Arr([1, 1, 3]), 'format', 'rgba8unorm-srgb', 'usage', TU_TEXTURE_BINDING, 'label', 'no paint'])).createView(O(['dimension', '2d-array']));
  // (to put back when an aircraft without paint pictures is drawn)
  noPaintView := paintView;
  paintSamp := d.createSampler(O(['magFilter', 'linear', 'minFilter', 'linear', 'mipmapFilter', 'linear', 'addressModeU', 'clamp-to-edge', 'addressModeV', 'clamp-to-edge', 'maxAnisotropy', 8]));
  font := NewArr;
  var fd := FONT_DATA;
  for var k in ['strs', 'gseg', 'gstart'] do
  begin
    var a := fd[k];
    var b := d.createBuffer(BufferDesc(Max(16, Ceil(JNum(a.byteLength) / 16) * 16), BU_STORAGE or BU_COPY_DST, 'font ' + k));
    d.queue.writeBuffer(b, 0, a);
    font.push(b);
  end;
  plMod := d.createShaderModule(ShaderDesc(PLANE_WGSL, 'plane'));
  plLayout := d.createPipelineLayout(O(['bindGroupLayouts', Arr([globalsLayout, planeLayout])]));
  plVertex := O([
    'module', plMod,
    'entryPoint', 'vs',
    'buffers', Arr([O([
      'arrayStride', 16 * 4,
      'attributes', Arr([
        O(['shaderLocation', 0, 'offset', 0, 'format', 'float32x3']),
        O(['shaderLocation', 1, 'offset', 12, 'format', 'float32x3']),
        O(['shaderLocation', 2, 'offset', 24, 'format', 'float32x4']),
        O(['shaderLocation', 3, 'offset', 40, 'format', 'float32x2']),
        O(['shaderLocation', 4, 'offset', 48, 'format', 'float32x4'])])])])]);
  // Cull nothing: the toolkit's thin parts (skins seen from inside the
  // cabin, propeller blades) are single-sided; the shader flips normals on back faces instead.
  planePipes := NewMap;
  planePipesFor(0);
  // model, info, params[6], cockpit[8], nav (shaders struct Plane)
  planeUniform := d.createBuffer(BufferDesc(PLANE_UNIFORM * 4, BU_UNIFORM or BU_COPY_DST));

  // ---- tonemap
  var postMod := d.createShaderModule(ShaderDesc(POST, 'post'));
  postLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'unfilterable-float'])]),
    O(['binding', 1, 'visibility', SS_FRAGMENT, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 2, 'visibility', SS_FRAGMENT, 'texture', O(['sampleType', 'float'])]),
    O(['binding', 3, 'visibility', SS_FRAGMENT, 'sampler', O(['type', 'filtering'])])])]));
  bloom := TBloom.Create(d);
  bloomOn := Undefined;
  lastPaintTex := JNull;
  postPipe := d.createRenderPipeline(O([
    'label', 'post',
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([postLayout])])),
    'vertex', O(['module', postMod, 'entryPoint', 'vs']),
    'fragment', O(['module', postMod, 'entryPoint', 'fs', 'targets', Arr([O(['format', format])])])]));
  postUniform := d.createBuffer(BufferDesc(16, BU_UNIFORM or BU_COPY_DST));
end;

function TRenderer.planePipesFor(kind: Integer): Variant;
begin
  if Truthy(planePipes.has(kind)) then exit(planePipes.get(kind));
  var d := device;
  var ms := O(['count', MSAA]);
  var depthOpaque := O(['format', DEPTH_FMT, 'depthWriteEnabled', true, 'depthCompare', 'greater']);
  var constants := O(['KIND', kind]);
  // the vertex stage needs the type too (the Hornet's nozzles move there)
  var vertex := ObjAssign(ObjAssign(NewObj, plVertex), O(['constants', constants]));
  var opaque := d.createRenderPipeline(O([
    'label', 'plane ' + IntToStr(kind),
    'layout', plLayout,
    'vertex', vertex,
    'fragment', O(['module', plMod, 'entryPoint', 'fs_opaque', 'targets', MAIN_TARGETS, 'constants', constants]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', depthOpaque,
    'multisample', ms]));
  var glass := d.createRenderPipeline(O([
    'label', 'glass ' + IntToStr(kind),
    'layout', plLayout,
    'vertex', vertex,
    'fragment', O([
      'module', plMod,
      'entryPoint', 'fs_glass',
      'constants', constants,
      'targets', Arr([O([
        'format', HDR_FMT,
        'blend', O([
          'color', O(['srcFactor', 'src-alpha', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add']),
          'alpha', O(['srcFactor', 'one', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add'])])]),
        O(['format', DIST_FMT, 'writeMask', 0])])]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH_FMT, 'depthWriteEnabled', false, 'depthCompare', 'greater']),
    'multisample', ms]));
  // the Hornet's exhaust plumes (shaders fs_plume), added to what is behind them
  var plume: Variant := JNull;
  if kind = 2 then
    plume := d.createRenderPipeline(O([
      'label', 'plume',
      'layout', plLayout,
      'vertex', vertex,
      'fragment', O([
        'module', plMod,
        'entryPoint', 'fs_plume',
        'constants', constants,
        'targets', Arr([O([
          'format', HDR_FMT,
          'blend', O([
            'color', O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'add']),
            'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])])]),
          O(['format', DIST_FMT, 'writeMask', 0])])]),
      'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
      'depthStencil', O(['format', DEPTH_FMT, 'depthWriteEnabled', false, 'depthCompare', 'greater']),
      'multisample', ms]));
  // the 747's displays into their atlas (and the Hornet's, ids 40..53)
  // (and the A350's, ids 100..113, in an atlas of its own: dispFor)
  var display: Variant := JNull;
  if (kind = 1) or (kind = 2) or (kind = 12) then
    display := d.createRenderPipeline(O([
      'label', 'displays',
      'layout', plLayout,
      'vertex', O(['module', plMod, 'entryPoint', 'vs_full']),
      'fragment', O(['module', plMod, 'entryPoint', 'fs_display', 'targets', Arr([O(['format', 'rgba16float'])]), 'constants', constants]),
      'primitive', O(['topology', 'triangle-list'])]));
  var shadow := shadowPipeline('plane ' + IntToStr(kind), plLayout, vertex);
  var pair := O(['opaque', opaque, 'glass', glass, 'display', display, 'plume', plume, 'shadow', shadow, 'refract', JNull]);
  planePipes.set(kind, pair);
  result := pair;
end;

function TRenderer.refractPipeFor(kind: Integer): Variant;
begin
  var pair := planePipesFor(kind);
  if Truthy(pair.refract) then exit(pair.refract);
  var d := device;
  var constants := O(['KIND', kind]);
  var vertex := ObjAssign(ObjAssign(NewObj, plVertex), O(['constants', constants]));
  pair.refract := d.createRenderPipeline(O([
    'label', 'canopy refraction ' + IntToStr(kind),
    'layout', d.createPipelineLayout(O(['bindGroupLayouts', Arr([globalsLayout, planeLayout, refrLayout])])),
    'vertex', vertex,
    'fragment', O([
      'module', plMod,
      'entryPoint', 'fs_refract',
      'constants', constants,
      'targets', Arr([O([
        'format', HDR_FMT,
        'blend', O([
          'color', O(['srcFactor', 'src-alpha', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add']),
          'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])])])])]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none'])]));
  result := pair.refract;
end;

function TRenderer.dispFor: Variant;
begin
  if Integer(Coalesce(planeKind, 0)) <> 12 then exit(dispView);
  if not Truthy(disp350) then
    disp350 := device.createTexture(O(['size', Arr([3072, 2048]), 'format', 'rgba16float', 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING, 'label', 'A350 displays'])).createView();
  result := disp350;
end;

procedure TRenderer.resize;
begin
  var dpr: Float;
  asm @dpr = Math.min(window.devicePixelRatio || 1, 2); end;
  dpr := dpr * scale;
  var w := Max(1, Floor(JNum(canvas.clientWidth) * dpr));
  var h := Max(1, Floor(JNum(canvas.clientHeight) * dpr));
  // Cap the pixel count: a fullscreen Retina or 5K display would otherwise
  // allocate several hundred MB of MSAA targets and can stall the whole machine.
  var cap := MAX_PIXELS / (w * h);
  if cap < 1 then
  begin
    var k := Sqrt(cap);
    w := Max(1, Floor(w * k));
    h := Max(1, Floor(h * k));
  end;
  if (w = size[0]) and (h = size[1]) then
  begin
    pendingSize := JNull;
    exit;
  end;
  // Wait until the size has stayed the same for a moment (a fullscreen animation).
  var now := PerfNow;
  if size[0] > 1 then
  begin
    var p := pendingSize;
    if IsNullish(p) or (JNum(p.w) <> w) or (JNum(p.h) <> h) then
    begin
      pendingSize := O(['w', w, 'h', h, 't', now]);
      exit;
    end;
    if now - JNum(p.t) < RESIZE_SETTLE_MS then exit;
  end;
  pendingSize := JNull;
  size := [w, h];
  canvas.width := w;
  canvas.height := h;
  for var t in [hdrMs, hdr, depth, distMs, dist] do if Truthy(t) then t.destroy();
  hdrMs := JNull;
  distMs := JNull;
  var d := device;
  if MSAA > 1 then hdrMs := d.createTexture(O(['size', Arr([w, h]), 'format', HDR_FMT, 'sampleCount', MSAA, 'usage', TU_RENDER_ATTACHMENT]));
  hdr := d.createTexture(O(['size', Arr([w, h]), 'format', HDR_FMT, 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING or TU_COPY_SRC]));
  depth := d.createTexture(O(['size', Arr([w, h]), 'format', DEPTH_FMT, 'sampleCount', MSAA, 'usage', TU_RENDER_ATTACHMENT]));
  if MSAA > 1 then distMs := d.createTexture(O(['size', Arr([w, h]), 'format', DIST_FMT, 'sampleCount', MSAA, 'usage', TU_RENDER_ATTACHMENT]));
  dist := d.createTexture(O(['size', Arr([w, h]), 'format', DIST_FMT, 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  bloom.resize(w, h, hdr);
  postGroup := d.createBindGroup(O(['layout', postLayout, 'entries', Arr([BindRes(0, hdr.createView()), BindBuffer(1, postUniform),
    BindRes(2, bloom.view), BindRes(3, bloom.sampler)])]));
  for var l in layers do if l.hasResize then l.resize(w, h);
end;

function TRenderer.aspect: Float;
begin
  result := size[0] / Max(1, size[1]);
end;

procedure TRenderer.setSnowMap(px: Variant; const c: TVec; weight: Float);
begin
  if not Truthy(px) then
  begin
    snowMap := JNull;
    exit;
  end;
  device.queue.writeTexture(O(['texture', snowTex]), px, O(['bytesPerRow', SNOW_N * 2]), Arr([SNOW_N, SNOW_N]));
  snowMap := O(['c', c, 'weight', weight]);
end;

// ---------------------------------------------------------------- terrain tiles

function TRenderer.uploadTile(t: Variant): Variant;
begin
  var d := device;
  var vbuf := d.createBuffer(BufferDesc(Integer(t.verts.byteLength), BU_VERTEX or BU_COPY_DST));
  d.queue.writeBuffer(vbuf, 0, t.verts);
  var tex: Variant := JNull;
  if Truthy(t.mips) then
  begin
    tex := d.createTexture(O(['size', Arr([t.size, t.size]), 'format', 'rgba8unorm-srgb', 'mipLevelCount', ArrLen(t.mips), 'usage', TU_TEXTURE_BINDING or TU_COPY_DST]));
    var s := Integer(t.size);
    for var i := 0 to ArrLen(t.mips) - 1 do
    begin
      d.queue.writeTexture(O(['texture', tex, 'mipLevel', i]), t.mips[i], O(['bytesPerRow', s * 4]), Arr([s, s]));
      s := Max(1, s shr 1);
    end;
  end;
  var chain := function (mips: Variant; size: Integer; const fmt: String; bpp: Integer): Variant
    begin
      if IsNullish(mips) or (ArrLen(mips) = 0) then exit(JNull);
      var tt := d.createTexture(O(['size', Arr([size, size]), 'format', fmt, 'mipLevelCount', ArrLen(mips), 'usage', TU_TEXTURE_BINDING or TU_COPY_DST]));
      var s := size;
      for var i := 0 to ArrLen(mips) - 1 do
      begin
        d.queue.writeTexture(O(['texture', tt, 'mipLevel', i]), mips[i], O(['bytesPerRow', s * bpp]), Arr([s, s]));
        s := Max(1, s shr 1);
      end;
      result := tt;
    end;
  var ms := Integer(OrElse(t.maskSize, 0));
  var mask := chain(t.maskMips, ms, 'rgba8unorm', 4);
  var light := chain(t.lightMips, ms, 'r8unorm', 1);
  var texV, maskV, lightV: Variant;
  if Truthy(tex) then texV := tex.createView() else texV := grey.createView();
  if Truthy(mask) then maskV := mask.createView() else maskV := noMask.createView();
  if Truthy(light) then lightV := light.createView() else lightV := noLight.createView();
  var group := d.createBindGroup(O(['layout', tileLayout, 'entries', Arr([
    BindRes(0, O(['buffer', tileU, 'size', 32])), BindRes(1, texV), BindRes(2, sampler), BindRes(3, maskV), BindRes(4, lightV)])]));
  result := O(['vbuf', vbuf, 'tex', tex, 'mask', mask, 'light', light, 'group', group, 'hasImg', Truthy(tex), 'hasMask', Truthy(mask), 'hasLight', Truthy(light)]);
end;

procedure TRenderer.destroyTile(g: Variant);
begin
  g.vbuf.destroy();
  if Truthy(g.tex) then g.tex.destroy();
  if Truthy(g.mask) then g.mask.destroy();
  if Truthy(g.light) then g.light.destroy();
end;

// ---------------------------------------------------------------- aircraft

function createBitmap(src, opts: Variant): Variant;
begin
  asm @result = createImageBitmap(@src, @opts); end;
end;

function TRenderer.setPlanePaint(bitmap: Variant; layers: Integer): Variant;
begin
  var d := device;
  var w := Floor(JNum(bitmap.width) / layers); var h := Integer(bitmap.height);
  var mips := Floor(Log2F(Max(w, h))) + 1;
  var t := d.createTexture(O([
    'size', Arr([w, h, layers]), 'mipLevelCount', mips, 'format', 'rgba8unorm-srgb', 'label', 'aircraft paint',
    'usage', TU_TEXTURE_BINDING or TU_COPY_DST or TU_RENDER_ATTACHMENT]));
  var me := Self;
  // one view of one level after the other (the JS awaits each in turn)
  var step: function(layer, level: Integer): Variant;
  step := function(layer, level: Integer): Variant
    begin
      if layer >= layers then
      begin
        me.paintView := t.createView(O(['dimension', '2d-array']));
        // (the texture behind it, for a caller that keeps only one: main a350Paint)
        me.lastPaintTex := t;
        exit(Resolved(me.paintView));
      end;
      if level >= mips then exit(step(layer + 1, 0));
      var lw := Max(w shr level, 1); var lh := Max(h shr level, 1);
      var opts: Variant := NewObj;
      if level > 0 then opts := O(['resizeWidth', lw, 'resizeHeight', lh, 'resizeQuality', 'high']);
      var p: Variant;
      asm @p = createImageBitmap(@bitmap, @layer * @w, 0, @w, @h, @opts); end;
      result := p.then(function (src: Variant): Variant
        begin
          d.queue.copyExternalImageToTexture(O(['source', src]), O(['texture', t, 'mipLevel', level, 'origin', Arr([0, 0, layer])]), Arr([lw, lh]));
          if Truthy(src.close) then src.close();
          result := step(layer, level + 1);
        end);
    end;
  result := step(0, 0);
end;

function TRenderer.setPlaneTextures(images: Variant; size: Integer): Variant;
begin
  var d := device;
  if ArrLen(images) = 0 then
  begin
    paintView := noPaintView;
    exit(Resolved(paintView));
  end;
  var mips := Floor(Log2F(size)) + 1;
  var t := d.createTexture(O([
    'size', Arr([size, size, ArrLen(images)]), 'mipLevelCount', mips, 'format', 'rgba8unorm-srgb', 'label', 'FlightGear textures',
    'usage', TU_TEXTURE_BINDING or TU_COPY_DST or TU_RENDER_ATTACHMENT]));
  var me := Self;
  var step: function(layer, level: Integer; img: Variant): Variant;
  step := function(layer, level: Integer; img: Variant): Variant
    begin
      if layer >= ArrLen(images) then
      begin
        me.paintView := t.createView(O(['dimension', '2d-array']));
        exit(Resolved(me.paintView));
      end;
      if level = 0 then
      begin
        var im := images[layer];
        var raw: Boolean;
        asm @raw = !!(@im).data && !(typeof ImageBitmap !== 'undefined' && @im instanceof ImageBitmap); end;
        if raw and IsUndef(img) then
        begin
          var pi_: Variant;
          asm @pi_ = createImageBitmap(new ImageData((@im).data, (@im).width, (@im).height)); end;
          exit(pi_.then(lambda (b: Variant): Variant => step(layer, 0, b)));
        end;
        if IsUndef(img) then img := im;
      end;
      if level >= mips then exit(step(layer + 1, 0, Undefined));
      var s := Max(size shr level, 1);
      var p := createBitmap(img, O(['resizeWidth', s, 'resizeHeight', s, 'resizeQuality', 'high', 'premultiplyAlpha', 'none', 'colorSpaceConversion', 'none']));
      result := p.then(function (src: Variant): Variant
        begin
          d.queue.copyExternalImageToTexture(O(['source', src]), O(['texture', t, 'mipLevel', level, 'origin', Arr([0, 0, layer])]), Arr([s, s]));
          if Truthy(src.close) then src.close();
          result := step(layer, level + 1, img);
        end);
    end;
  result := step(0, 0, Undefined);
end;

procedure TRenderer.makeGlobalsGroup;
begin
  var st: Variant;
  if Truthy(shadowTex) then st := shadowTex else st := shadowDummy;
  globalsGroup := device.createBindGroup(O(['layout', globalsLayout, 'entries', Arr([
    BindBuffer(0, globals), BindRes(1, lutView), BindRes(2, lutSamp),
    BindRes(3, st.createView(O(['dimension', '2d-array']))), BindRes(4, shadowSamp)])]));
end;

procedure TRenderer.setShadows(asize: Integer);
begin
  if asize = shadowSize then exit;
  if Truthy(shadowTex) then shadowTex.destroy();
  if asize > 0 then
    shadowTex := device.createTexture(O(['size', Arr([asize, asize, 3]), 'format', SHADOW_FORMAT, 'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING, 'label', 'shadow cascades']))
  else shadowTex := JNull;
  if Truthy(shadowTex) then
  begin
    shadowViews := NewArr;
    for var i := 0 to 2 do shadowViews.push(shadowTex.createView(O(['dimension', '2d', 'baseArrayLayer', i, 'arrayLayerCount', 1])));
  end else shadowViews := JNull;
  shadowSize := asize;
  makeGlobalsGroup;
end;

function TRenderer.shadowPipeline(const lbl: String; layout, vertex: Variant; cull: String = 'none'): Variant;
begin
  result := device.createRenderPipeline(O([
    'label', lbl + ' shadow',
    'layout', layout,
    'vertex', vertex,
    'primitive', O(['topology', 'triangle-list', 'cullMode', cull]),
    'depthStencil', O(['format', SHADOW_FORMAT, 'depthWriteEnabled', true, 'depthCompare', 'less', 'depthBias', 2, 'depthBiasSlopeScale', 2.5])]));
end;

function crL(const u, v: TVec): TVec;
begin
  result := [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
end;

function nrmL(const u: TVec): TVec;
begin
  var l := Hypot3(u[0], u[1], u[2]);
  result := [u[0] / l, u[1] / l, u[2] / l];
end;

function dtL(const u, v: TVec): Float;
begin
  result := u[0] * v[0] + u[1] * v[1] + u[2] * v[2];
end;

function TRenderer.cascades(const cam, dir, sun: TVec): Variant;
begin
  var zv: TVec := sun;
  var a: TVec;
  if Abs(zv[2]) < 0.9 then a := [0.0, 0.0, 1.0] else a := [1.0, 0.0, 0.0];
  var x := nrmL(crL(a, zv)); var y := crL(zv, x);
  var vps := NewArr; var texels := NewArr;
  var cas := CASCADE_FAR;
  for var ci := 0 to cas.Length - 1 do
  begin
    var farM: Float := cas[ci];
    var r := farM * 0.62;
    var texel := (2 * r) / shadowSize;
    // the box's centre ahead of the camera, snapped in the light's own plane (absolute coordinates)
    var c: TVec := [dir[0] * farM * 0.4, dir[1] * farM * 0.4, dir[2] * farM * 0.4];
    var abs_: TVec := [cam[0] + c[0], cam[1] + c[1], cam[2] + c[2]];
    var ax := dtL(abs_, x); var ay := dtL(abs_, y);
    var sx := MathRound(ax / texel) * texel - ax; var sy := MathRound(ay / texel) * texel - ay;
    c := [c[0] + x[0] * sx + y[0] * sy, c[1] + x[1] * sx + y[1] * sy, c[2] + x[2] * sx + y[2] * sy];
    // depth: from 3 km toward the sun to 3 km away from it
    var DD: Float := Max(3000.0, farM);
    var m := F32(16);
    m[0] := x[0] / r; m[4] := x[1] / r; m[8] := x[2] / r; m[12] := -dtL(c, x) / r;
    m[1] := y[0] / r; m[5] := y[1] / r; m[9] := y[2] / r; m[13] := -dtL(c, y) / r;
    var dd2 := 2 * DD;
    var z0: Float := zv[0]; var z1: Float := zv[1]; var z2: Float := zv[2];
    m[2] := -z0 / dd2;
    m[6] := -z1 / dd2;
    m[10] := -z2 / dd2;
    m[14] := (DD + dtL(c, zv)) / dd2;
    m[15] := 1;
    vps.push(m);
    texels.push(texel);
  end;
  result := O(['vps', vps, 'texels', texels]);
end;

procedure TRenderer.setPlaneModel(model: TModel; interleave: TInterleaveFn);
begin
  var d := device;
  if Truthy(plane) then
  begin
    plane.vbuf.destroy();
    plane.ibuf.destroy();
    plane.poses.destroy();
    plane.tears.destroy();
  end;
  var nv := 0; var ni := 0;
  for var p in model.pieces do
  begin
    nv := nv + p.mesh.pos.Length div 3;
    ni := ni + p.mesh.idx.Length;
  end;
  var verts := F32(nv * 16);
  var idx := U32(ni);
  var draws := NewArr;
  var vo := 0; var io := 0;
  for var i := 0 to model.pieces.Length - 1 do
  begin
    var p := model.pieces[i];
    var v := interleave(p.mesh);
    verts.set(v, vo * 16);
    var ia: Variant;
    var ii := p.mesh.idx;
    asm @ia = @ii; end;
    idx.set(ia, io);
    var mt := p.mesh.mat;
    var trans := p.glass and (mt.Length > 0) and (MathRound(mt[0]) = 18);
    var k := 0;
    while (k < mt.Length) and not trans do
    begin
      var m := MathRound(mt[k]);
      if (m = 7) or (m = 16) or (m = 17) then
      begin
        trans := true;
        break;
      end;
      k := k + 4;
    end;
    // (material 17: the Hornet's exhaust plume, drawn only in its own pass)
    var plume := (mt.Length > 0) and (MathRound(mt[0]) = 17);
    draws.push(O(['piece', i, 'first', io, 'count', ii.Length, 'base', vo, 'trans', trans, 'plume', plume]));
    vo := vo + p.mesh.pos.Length div 3;
    io := io + ii.Length;
  end;
  var vbuf := d.createBuffer(BufferDesc(Max(16, Integer(verts.byteLength)), BU_VERTEX or BU_COPY_DST));
  d.queue.writeBuffer(vbuf, 0, verts);
  var ibuf := d.createBuffer(BufferDesc(Max(16, Integer(idx.byteLength)), BU_INDEX or BU_COPY_DST));
  d.queue.writeBuffer(ibuf, 0, idx);
  // one pose (and one set of breaks) per piece, then MAX_DEBRIS slots for the parts that broke away
  var slots := model.pieces.Length + MAX_DEBRIS;
  var poses := d.createBuffer(BufferDesc(slots * 64, BU_STORAGE or BU_COPY_DST));
  var tears := d.createBuffer(BufferDesc(slots * 48, BU_STORAGE or BU_COPY_DST));
  d.queue.writeBuffer(tears, 0, F32(slots * 12));
  var gs := planeGroups(poses, tears);
  plane := O(['dispGroup', gs.dispGroup, 'vbuf', vbuf, 'ibuf', ibuf, 'poses', poses, 'tears', tears, 'group', gs.group, 'draws', draws,
    'n', model.pieces.Length, 'poseData', F32(slots * 16), 'tearData', F32(slots * 12), 'debris', 0, 'torn', false]);
end;

function TRenderer.planeGroups(poses, tears: Variant): Variant;
begin
  var d := device;
  var mv: Variant;
  if canopy <> nil then mv := OrElse(canopy.mapView, dryView) else mv := dryView;
  var make := function (atlas: Variant): Variant
    begin
      result := d.createBindGroup(O(['layout', planeLayout, 'entries', Arr([
        BindBuffer(0, planeUniform), BindBuffer(1, poses), BindRes(2, noiseView), BindRes(3, &repeat),
        BindBuffer(4, font[0]), BindBuffer(5, font[1]), BindBuffer(6, font[2]),
        BindRes(7, atlas), BindRes(8, dispSamp), BindRes(9, paintView), BindRes(10, paintSamp), BindBuffer(11, tears),
        BindRes(12, mv)])]));
    end;
  var g := make(dispFor);
  result := O(['group', g, 'dispGroup', make(dispBlank)]);
end;

procedure TRenderer.setPaint(view: Variant);
begin
  paintView := view;
  if Truthy(plane) then ObjAssign(plane, planeGroups(plane.poses, plane.tears));
end;

procedure TRenderer.setCanopy(sys: TCanopyBase);
begin
  canopy := sys;
  if Truthy(plane) then ObjAssign(plane, planeGroups(plane.poses, plane.tears));
end;

procedure TRenderer.drawCanopyRefraction(enc, f: Variant);
begin
  var d := device;
  var P := plane;
  var w := size[0];
  var h := size[1];
  if (not Truthy(hdrCopy)) or (Integer(hdrCopy.width) <> w) or (Integer(hdrCopy.height) <> h) then
  begin
    if Truthy(hdrCopy) then hdrCopy.destroy();
    hdrCopy := d.createTexture(O(['size', Arr([w, h]), 'format', HDR_FMT, 'usage', TU_COPY_DST or TU_TEXTURE_BINDING, 'label', 'frame for the canopy']));
    refrGroup := JNull;
  end;
  if (not Truthy(refrGroup)) or not SameValue(refrDist, dist) then
  begin
    refrDist := dist;
    refrGroup := d.createBindGroup(O(['layout', refrLayout, 'entries', Arr([
      BindRes(0, hdrCopy.createView()), BindRes(1, dist.createView()), BindRes(2, clampSamp)])]));
  end;
  enc.copyTextureToTexture(O(['texture', hdr]), O(['texture', hdrCopy]), Arr([w, h]));
  var pass := enc.beginRenderPass(O(['label', 'canopy refraction', 'colorAttachments', Arr([O(['view', hdr.createView(), 'loadOp', 'load', 'storeOp', 'store'])])]));
  pass.setPipeline(refractPipeFor(Integer(Coalesce(planeKind, 0))));
  pass.setBindGroup(0, globalsGroup);
  pass.setBindGroup(1, P.group);
  pass.setBindGroup(2, refrGroup);
  pass.setVertexBuffer(0, P.vbuf);
  pass.setIndexBuffer(P.ibuf, 'uint32');
  for var di := 0 to ArrLen(P.draws) - 1 do
  begin
    var dr := P.draws[di];
    if Truthy(dr.trans) and (not Truthy(dr.plume)) and ((not Truthy(f.plane.visible)) or Truthy(f.plane.visible[dr.piece])) then
      pass.drawIndexed(dr.count, 1, dr.first, dr.base, dr.piece);
  end;
  pass.&end();
end;

// ---------------------------------------------------------------- frame

function flatOrSelf(v: Variant): Variant;
begin
  if Truthy(v.subarray) then result := v else result := v.flat();
end;

procedure TRenderer.render(f: Variant);
begin
  Self.resize;
  var d := device;
  var g := F32(GLOBALS_SIZE div 4);
  g.set(f.viewProj, 0);
  g.set(f.invViewProj, 16);
  g.set(Arr([f.camUp[0], f.camUp[1], f.camUp[2], f.camH]), 32);
  g.set(Arr([f.sun[0], f.sun[1], f.sun[2], f.sunI]), 36);
  g.set(Arr([f.time, exposure, 0.004, 0]), 40);
  if Truthy(f.spot) then g.set(f.spot, 48);
  // the season on the vegetation (sw.season): turn, dormancy
  if Truthy(f.season) then g.set(f.season, 112);
  // the moon: direction, illuminance (main moonDir)
  if Truthy(f.moon) then g.set(f.moon, 116);
  // the sun's shadow cascades (none at night: the sun is under the horizon)
  var sun := TVec(f.sun); var camUp := TVec(f.camUp);
  var sunUp := sun[0] * camUp[0] + sun[1] * camUp[1] + sun[2] * camUp[2];
  shadowsOn := (shadowSize > 0) and (sunUp > -0.02) and Truthy(f.dir);
  if shadowsOn then
  begin
    var cs := Self.cascades(TVec(f.cam), TVec(f.dir), sun);
    var vps := cs.vps; var texels := cs.texels;
    for var i := 0 to ArrLen(vps) - 1 do g.set(vps[i], 60 + i * 16);
    // (w: 2 a soft 3 x 3 filter, 1 four look-ups: for the smaller maps, and Safari)
    var mode := 1;
    if shadowSize >= 2048 then mode := 2;
    g.set(Arr([texels[0], texels[1], texels[2], mode]), 108);
    for var c := 0 to 2 do
    begin
      var gc := g.slice();
      gc.set(vps[c], 0);
      d.queue.writeBuffer(shadowGlobals[c], 0, gc);
    end;
  end;
  d.queue.writeBuffer(globals, 0, g);
  // lights bloom more at night, when the eye is dark-adapted (post.wgsl finish: 0.035 by day, 0.06 at night)
  var bloomK := 0.035 + 0.025 * (1 - Min(Max((sunUp + 0.1) / 0.2, 0), 1));
  if SameValue(bloomOn, false) then bloomK := 0;
  d.queue.writeBuffer(postUniform, 0, F32(Arr([exposure, bloomK, 0, 0])));

  var nTiles := Min(ArrLen(f.tiles), maxTileSlots);
  var tu := tileUData;
  for var i := 0 to nTiles - 1 do
  begin
    var t := f.tiles[i]; var o := i * 64;
    tu[o] := t.rel[0];
    tu[o + 1] := t.rel[1];
    tu[o + 2] := t.rel[2];
    tu[o + 3] := 0;
    if Truthy(t.gpu.hasImg) then tu[o + 4] := 1 else tu[o + 4] := 0;
    if Truthy(t.gpu.hasMask) then tu[o + 5] := 1 else tu[o + 5] := 0;
    if Truthy(t.gpu.hasLight) then tu[o + 6] := 1 else tu[o + 6] := 0;
    tu[o + 7] := 0;
  end;
  if nTiles > 0 then d.queue.writeBuffer(tileU, 0, tu, 0, nTiles * 64);
  // the sea's waves (own compute submit, before the main pass) and the terrain's frame state
  var gr := ground;
  var tw := terrainWData;
  tw.fill(0);
  if Assigned(ocean) and Truthy(gr.waves) then
  begin
    try
      ocean.update(f);
      if not Truthy(oceanG) then oceanG := F32(12 + 3 * 4 * 16);
      ocean.globals(oceanG, 0);
      tw.set(oceanG.subarray(0, 12), 0);
      tw[7] := 1;
    except
      on e: Exception do
      begin
        ConsoleWarn('ocean: ' + e.Message);
        ocean := nil;
      end;
    end;
  end;
  var en := enu(TVec(f.cam));
  var east := en[0]; var north := en[1];
  tw.set(Arr([east[0], east[1], east[2], 0]), 12);
  tw.set(Arr([north[0], north[1], north[2], 0]), 16);
  tw.set(gr.snow, 20);
  tw.set(Arr([gr.nightLights, gr.wet, FMod(JNum(f.time), 3600), 0]), 24);
  // the real snow cover's map: its centre relative to the camera + half its side; east + how much it counts; north
  var sm := snowMap;
  if Truthy(sm) and (JNum(sm.weight) > 0) then
  begin
    var sc := TVec(sm.c);
    var sen := enu(sc);
    var se := sen[0]; var sn := sen[1];
    var cam := TVec(f.cam);
    tw.set(Arr([sc[0] - cam[0], sc[1] - cam[1], sc[2] - cam[2], SNOW_N * SNOW_CELL * 0.5, se[0], se[1], se[2], sm.weight, sn[0], sn[1], sn[2], 0]), 28);
  end;
  d.queue.writeBuffer(terrainW, 0, tw);

  var pl := Truthy(plane) and Truthy(f.plane);
  if pl then
  begin
    if not Truthy(planeData) then planeData := F32(PLANE_UNIFORM);
    var u := planeData;
    u.fill(0);
    var fp := f.plane;
    u.set(fp.model, 0);
    if Truthy(fp.inside) then u[16] := 1 else u[16] := 0;
    // the water on the windows (shaders fs_glass): wetness, beads and flow phases
    if Truthy(fp.glass) then u.set(fp.glass, 17);
    // instrument readings (render/instruments): params[6], cockpit[8], nav
    if Truthy(fp.params) then u.set(flatOrSelf(fp.params), 20);
    if Truthy(fp.cockpit) then u.set(flatOrSelf(fp.cockpit), 44);
    if Truthy(fp.nav) then u.set(fp.nav, 76);
    // the paint scheme (aircraft/liveries): 8 floats, or 16 for the Robin (its tips and airframe colours go to livery2)
    if Truthy(livery) then
    begin
      u.set(livery.subarray(0, 8), 80);
      if ArrLen(livery) > 8 then u.set(livery.subarray(8, 16), 92);
    end;
    // surface relief and wear on the aircraft (the high preset only)
    if planeDetail then u[88] := 1 else u[88] := 0;
    // the aircraft type the shader paints (Spec id: 0 the Cessna, 8 the Robin)
    u[89] := Coalesce(planeKind, 0);
    // the Hornet's engines (pit18): how far the afterburners are lit, how hard they run dry
    if Truthy(planeEngine) then u.set(planeEngine, 90);
    // the 747's airline name (shaders Plane.title): 4 u32, 8-bit glyphs, length in the top byte
    if Truthy(planeTitle) then
    begin
      if not Truthy(planeDataU) then planeDataU := U32(u.buffer);
      planeDataU.set(planeTitle.subarray(0, 4), 100);
    end;
    // a lasting dent (damage crumple), on the aircraft's own pieces only
    if Truthy(fp.dent) then u.set(fp.dent, 104);
    u[112] := plane.n;
    // the water on the canopy (sw.canopy.system planeVec): film, refraction, on
    if canopy <> nil then
    begin
      var cv := canopy.planeVec(Truthy(fp.inside));
      u.set(Arr([cv[0], cv[1], cv[2], cv[3]]), 116);
    end;
    // the A350's display readings (shaders Plane.a350: Rust's cockpit globals rows 8..21)
    if Truthy(fp.a350) then u.set(fp.a350, 120);
    d.queue.writeBuffer(planeUniform, 0, u);
    var P := plane; var pd := P.poseData; var n := Integer(P.n);
    for var i := 0 to n - 1 do pd.set(fp.poses[i], i * 16);
    // the breaks: the pieces' own (a stump), then each part that has broken away, its placement taken back out of P.model
    var td := P.tearData;
    var deb: Variant;
    if Truthy(fp.debris) then deb := fp.debris.slice(0, MAX_DEBRIS) else deb := NewArr;
    var torn := Truthy(fp.tears) or (ArrLen(deb) > 0);
    if torn or Truthy(P.torn) then
    begin
      var span := (n + Max(ArrLen(deb), Integer(P.debris))) * 12;
      td.fill(0, 0, span);
      var put := procedure (k: Integer; t: Variant; jag, chr_: Float)
        begin
          td[k * 12 + 10] := chr_;
          if not Truthy(t) then exit;
          var t0 := asTear(t[0]); var t1 := asTear(t[1]);
          td.set(Arr([t0.gpu[0], t0.gpu[1], t0.gpu[2], t0.gpu[3]]), k * 12);
          td.set(Arr([t1.gpu[0], t1.gpu[1], t1.gpu[2], t1.gpu[3]]), k * 12 + 4);
          td[k * 12 + 8] := t0.mode;
          td[k * 12 + 9] := t1.mode;
          td[k * 12 + 11] := jag;
        end;
      if Truthy(fp.tears) then
        for var i := 0 to n - 1 do
        begin
          var jg: Float := 0.14;
          if Truthy(fp.jags) then jg := JNum(Coalesce(fp.jags[i], 0.14));
          put(i, fp.tears[i], jg, 0);
        end;
      if ArrLen(deb) > 0 then
      begin
        var inv := rigidInverse(toFloats(fp.model));
        for var k := 0 to ArrLen(deb) - 1 do
        begin
          var e := deb[k];
          var mm := m4Mul(inv, toFloats(e.model));
          var mv: Variant;
          asm @mv = @mm; end;
          pd.set(mv, (n + k) * 16);
          put(n + k, e.tears, JNum(e.jag), JNum(OrElse(e.char, 0)));
        end;
      end;
      d.queue.writeBuffer(P.tears, 0, td, 0, span);
      P.torn := torn;
    end;
    P.debris := ArrLen(deb);
    P.deb := deb;
    d.queue.writeBuffer(P.poses, 0, pd, 0, (n + ArrLen(deb)) * 16);
  end;

  var pf := perf;
  for var l in layers do
  begin
    if not l.hasPrepare then continue;
    var t0 := PerfNow;
    l.prepare(f);
    var lk := l.&label;
    if lk = '' then lk := l.ClassName;
    pf.layers[lk] := JNum(Coalesce(pf.layers[lk], 0)) * 0.9 + (PerfNow - t0) * 0.1;
  end;
  var tEnc := PerfNow;
  var enc := d.createCommandEncoder();
  // work a layer does on the GPU before anything is drawn (the canopy's drops)
  for var l in layers do if l.hasEncode then l.encode(enc, f);
  var clear := Arr([0, 0, 0, 1]);
  // the sun's transmittance for this frame's haze
  begin
    var lp := enc.beginRenderPass(O(['label', 'transmittance', 'colorAttachments', Arr([O(['view', lut.createView(), 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', clear])])]));
    lp.setPipeline(lutPipe);
    lp.setBindGroup(0, lutGroup);
    lp.draw(3);
    lp.&end();
    var sp := enc.beginRenderPass(O(['label', 'sky view', 'colorAttachments', Arr([O(['view', skyLut.createView(), 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', clear])])]));
    sp.setPipeline(skyLutPipe);
    sp.setBindGroup(0, globalsGroup);
    sp.draw(3);
    sp.&end();
  end;
  var kind := Integer(Coalesce(planeKind, 0));
  // The 747's glass displays into their atlas, from this frame's readings.
  var pipes: Variant := JNull;
  if pl then pipes := planePipesFor(kind);
  if Truthy(pipes) and Truthy(pipes.display) then
  begin
    var dp := enc.beginRenderPass(O(['label', 'displays', 'colorAttachments', Arr([O(['view', dispFor, 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', clear])])]));
    dp.setPipeline(pipes.display);
    dp.setBindGroup(0, globalsGroup);
    dp.setBindGroup(1, plane.dispGroup);
    dp.draw(3);
    dp.&end();
  end;
  // ---- the sun's shadow map: whatever casts, drawn from the sun into each cascade
  var visible := function (piece: Integer): Boolean
    begin
      result := (not Truthy(f.plane.visible)) or Truthy(f.plane.visible[piece]);
    end;
  if shadowsOn then
  begin
    for var c := 0 to 2 do
    begin
      var sp := enc.beginRenderPass(O(['label', 'shadow ' + IntToStr(c), 'colorAttachments', NewArr,
        'depthStencilAttachment', O(['view', shadowViews[c], 'depthLoadOp', 'clear', 'depthStoreOp', 'store', 'depthClearValue', 1])]));
      sp.setBindGroup(0, shadowGroups[c]);
      if pl and not Truthy(f.plane.inside) then
      begin
        var P := plane;
        sp.setPipeline(planePipesFor(kind).shadow);
        sp.setBindGroup(1, P.group);
        sp.setVertexBuffer(0, P.vbuf);
        sp.setIndexBuffer(P.ibuf, 'uint32');
        for var di := 0 to ArrLen(P.draws) - 1 do
        begin
          var dr := P.draws[di];
          if (not Truthy(dr.plume)) and (not Truthy(dr.trans)) and visible(Integer(dr.piece)) then sp.drawIndexed(dr.count, 1, dr.first, dr.base, dr.piece);
        end;
        for var k := 0 to Integer(P.debris) - 1 do
        begin
          var dr := P.draws[P.deb[k].piece];
          if Truthy(dr) and (not Truthy(dr.plume)) and (not Truthy(dr.trans)) then sp.drawIndexed(dr.count, 1, dr.first, dr.base, Integer(P.n) + k);
        end;
      end;
      for var l in layers do
        if l.hasDrawShadow then
        begin
          l.drawShadow(sp, c, f);
          sp.setBindGroup(0, shadowGroups[c]);
        end;
      sp.&end();
    end;
  end;

  var a0, a1: Variant;
  if MSAA > 1 then
  begin
    a0 := O(['view', hdrMs.createView(), 'resolveTarget', hdr.createView(), 'loadOp', 'clear', 'storeOp', 'discard', 'clearValue', clear]);
    a1 := O(['view', distMs.createView(), 'resolveTarget', dist.createView(), 'loadOp', 'clear', 'storeOp', 'discard', 'clearValue', Arr([60000, 0, 0, 1])]);
  end else
  begin
    a0 := O(['view', hdr.createView(), 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', clear]);
    a1 := O(['view', dist.createView(), 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', Arr([60000, 0, 0, 1])]);
  end;
  var pass := enc.beginRenderPass(O([
    'colorAttachments', Arr([a0, a1]),
    'depthStencilAttachment', O(['view', depth.createView(), 'depthLoadOp', 'clear', 'depthStoreOp', 'discard', 'depthClearValue', 0])]));
  pass.setBindGroup(0, globalsGroup);
  pass.setPipeline(skyPipe);
  pass.setBindGroup(1, skyTexGroup);
  pass.draw(3);

  pass.setPipeline(terrainPipe);
  pass.setBindGroup(2, terrainWGroup);
  pass.setIndexBuffer(tileIndex, 'uint16');
  for var i := 0 to nTiles - 1 do
  begin
    var t := f.tiles[i];
    pass.setBindGroup(1, t.gpu.group, Arr([i * 256]));
    pass.setVertexBuffer(0, t.gpu.vbuf);
    pass.drawIndexed(tileIndexCount);
  end;
  for var l in layers do
    if l.hasDrawOpaque then
    begin
      l.drawOpaque(pass, f);
      pass.setBindGroup(0, globalsGroup);
    end;

  if pl then
  begin
    var P := plane;
    pass.setBindGroup(1, P.group);
    pass.setVertexBuffer(0, P.vbuf);
    pass.setIndexBuffer(P.ibuf, 'uint32');
    pass.setPipeline(planePipesFor(kind).opaque);
    for var di := 0 to ArrLen(P.draws) - 1 do
    begin
      var dr := P.draws[di];
      if (not Truthy(dr.plume)) and visible(Integer(dr.piece)) then pass.drawIndexed(dr.count, 1, dr.first, dr.base, dr.piece);
    end;
    // the parts that broke away, each a piece in a slot of its own
    for var k := 0 to Integer(P.debris) - 1 do
    begin
      var dr := P.draws[P.deb[k].piece];
      if Truthy(dr) and not Truthy(dr.plume) then pass.drawIndexed(dr.count, 1, dr.first, dr.base, Integer(P.n) + k);
    end;
    pass.setPipeline(planePipesFor(kind).glass);
    for var di := 0 to ArrLen(P.draws) - 1 do
    begin
      var dr := P.draws[di];
      if Truthy(dr.trans) and (not Truthy(dr.plume)) and visible(Integer(dr.piece)) then pass.drawIndexed(dr.count, 1, dr.first, dr.base, dr.piece);
    end;
    for var k := 0 to Integer(P.debris) - 1 do
    begin
      var dr := P.draws[P.deb[k].piece];
      if Truthy(dr) and Truthy(dr.trans) and not Truthy(dr.plume) then pass.drawIndexed(dr.count, 1, dr.first, dr.base, Integer(P.n) + k);
    end;
    var plumePipe := planePipesFor(kind).plume;
    if Truthy(plumePipe) and Truthy(planeEngine) and (JNum(planeEngine[0]) + JNum(planeEngine[1]) > 0.002) then
    begin
      pass.setPipeline(plumePipe);
      for var di := 0 to ArrLen(P.draws) - 1 do
      begin
        var dr := P.draws[di];
        if Truthy(dr.plume) and visible(Integer(dr.piece)) then pass.drawIndexed(dr.count, 1, dr.first, dr.base, dr.piece);
      end;
    end;
  end;
  for var l in layers do
    if l.hasDrawTransparent then
    begin
      pass.setBindGroup(0, globalsGroup);
      l.drawTransparent(pass, f);
    end;
  pass.&end();
  for var l in layers do if l.hasPost then l.post(enc, f, O(['hdr', hdr, 'dist', dist]));
  // the drops on the canopy bend all of it (the clouds, the rain): drawn last
  if pl and (canopy <> nil) and canopy.refractNow(Truthy(f.plane.inside)) then drawCanopyRefraction(enc, f);
  if not SameValue(bloomOn, false) then bloom.encode(enc);

  var post := enc.beginRenderPass(O(['colorAttachments', Arr([O(['view', ctx.getCurrentTexture().createView(), 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', clear])])]));
  post.setPipeline(postPipe);
  post.setBindGroup(0, postGroup);
  post.draw(3);
  post.&end();
  d.queue.submit(Arr([enc.finish()]));
  pf.encode := JNum(pf.encode) * 0.9 + (PerfNow - tEnc) * 0.1;
  // how long the GPU takes for a frame: submit to done, every 15th frame
  perfFrame := perfFrame + 1;
  if (perfFrame mod 15 = 0) and not perfWait then
  begin
    perfWait := true;
    var tw0 := PerfNow;
    var me := Self;
    d.queue.onSubmittedWorkDone().then(procedure (x: Variant)
      begin
        if Truthy(pf.gpu) then pf.gpu := JNum(pf.gpu) * 0.6 + (PerfNow - tw0) * 0.4 else pf.gpu := PerfNow - tw0;
        me.perfWait := false;
      end);
  end;
end;

end.
