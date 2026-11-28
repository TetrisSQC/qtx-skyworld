unit sw.detail.layer;

// 1:1 port of NativeJS/src/detail/layer.js
// Detail layer: streams the buildings, trees, roads and traffic of the DATA_ZOOM map tiles
// round the camera (the building half of world.rs `update`), builds them in
// Web Workers (sw.detail.worker, role 'detail'), and draws them in the renderer's main pass.
//
// Buildings: one vertex / index buffer per tile, its full geometry near the
// camera and its far stand-ins beyond, dissolving into each other between
// FAR0 and FAR1 (dithered), frustum culled per tile.
// Trees: every loaded tile's trees live in one GPU pool (a slot per tile). A
// compute pass each frame culls them against the frustum, picks a level of
// detail per tree and appends it to the list of its (model, level); each list
// is drawn with one indirect, instanced draw.
//
// Tiles are JS objects (as the worker hands their data over); t.id is the TTileId,
// t.key its key. The pipeline descriptors are JS literals in the original's order
// (initGpu), the logic is Pascal. JS `draw` (the list) is drawList, `cars()` prepareCars,
// `destroy` destroyLayer.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.workers, sw.render.renderer, sw.terrain.world, sw.terrain.tilebuild,
  sw.detail.shaders, sw.detail.roads, sw.detail.cars, sw.detail.trees, sw.detail.buildings, sw.detail.impostor, sw.destruct, sw.webgpu;

const
  // buildings left out of a tile's mesh at most (the latest; sw.detail.shaders BUILDINGS)
  GONE = 12;

type
  TDetailLayer = class(TRenderLayer)
  public
    r: TRenderer;
    world: TWorld;
    enabled, buildingsOn, treesOn, roadsOn, carsOn: Boolean;
    // local solar hour (main sets it): how busy the roads are, headlights
    hour: Float;
    range, treeDensity, treeFar: Float;
    // traffic: drawn within carRange, the detailed model within carNear, parked cars within parkedRange (m)
    carRange, carNear, parkedRange: Float;
    maxTiles: Integer;
    // tiles asked for before the last rebuild() are thrown away when they come
    gen: Integer;
    // key -> {state, id, key, center, radius, gpu, slot, fp, lastUsed, shown, ...}
    tiles: Variant;
    frame, inFlight: Integer;
    done, drawList, roadDraw, carDraws, fallDraws: Variant;
    // {tiles, loading, trees, buildingVerts, buildMs, cars}
    stats: Variant;
    workers: Variant;
    nextW: Integer;
    freeSlots: TIntArray;
    lastT: Float;
    // the trees coming down (sw.destruct TFallTrees), drawn while near
    falling: Variant;
    // OurAirports' runways near a tile (sw.airports runwayIndex): a JS function of {latLon}
    runwaysIn: Variant;
    treeDraw: Boolean;
    carTick: Integer;
    fallCap: Integer;
    // GPU objects (JS)
    bLayout, slotsU, slotsData, sharedGroup, goneB, bPipe, bPipeWhole, bShadow: Variant;
    treeMeshes, tVerts, tIdx, pool, slotBuf, slotData, counters, vis, args, cullU, treeU: Variant;
    cullPipe, cullGroup, finishPipe, finishGroup, imp, impSamp, tLayout, tPipe, tShadow, fPipe, fShadow: Variant;
    fallBuf, fallData, tGroups, fGroup, rLayout, rPipe: Variant;
    carMeshes, cVerts, cIdx, cInst, cInstData, cPipe: Variant;
    // opts: {buildings = true, trees = true, roads, cars, range = 1 (reach factor), treeDensity = 1,
    //        treeFar = 3200 (m), maxTiles = 48, workers = 2, imagery (URL template)}
    constructor Create(renderer: TRenderer; aworld: TWorld; opts: Variant);
    procedure initGpu;
    procedure onMessage(m: Variant);
    procedure upload(t, data: Variant);
    procedure release(t: Variant);
    // Build every tile again (what they are built from changed: the runways known, runwaysIn).
    procedure rebuild;
    procedure prepare(f: Variant); override;
    // Drive the cars of the tiles near the camera and fill the instance list (one run per model and level).
    procedure prepareCars(ready: Variant; const cam: TVec; dt: Float; fr: TFrustum);
    // The falling trees near enough to see, as instances grouped by model (full detail).
    procedure prepareFalling(const cam: TVec);
    procedure drawFalling(pass, pipe: Variant);
    // Into the sun's shadow map: the buildings, and the trees in the nearest cascade.
    procedure drawShadow(pass: Variant; c: Integer; f: Variant); override;
    procedure drawOpaque(pass, f: Variant); override;
    // Building over a lat/lon (radians): {base, top, tile, idx} or null.
    function building(lat, lon: Float): Variant;
    // A standing building as sw.destruct Rubble wants it: {ring, base, top, wall, roof, centre}.
    function footprint(tile: Variant; idx: Integer): Variant;
    // The standing buildings with their middle within r m of a planet-frame point: [{tile, idx, d}].
    function buildingsNear(p: Variant; r: Float): Variant;
    // A building brought down: gone from its tile's mesh and from what the aircraft can hit.
    procedure knockDown(tile: Variant; idx: Integer);
    procedure applyGone(t: Variant);
    // The standing trees within r metres (horizontally) of a planet-frame point.
    function treesNear(p: Variant; r: Float): Variant;
    // A tree knocked down: gone from the forest.
    procedure fellTree(ref: Variant);
    procedure destroyLayer;
  end;

implementation

const
  // floats per car instance: pos (camera-relative) + lights, forward, paint
  CI = 12;
  // cars drawn at most; moving cars simulated within SIM_RANGE, drawn within CAR_RANGE, far model beyond CAR_NEAR (m)
  MAX_CARS = 6000;
  SIM_RANGE = 2200;
  CAR_RANGE = 1800;
  CAR_NEAR = 140;
  SLOT = 1 shl SLOT_BITS;
  NBUCKET = NVAR * LODS;

// visible-list room per (model, level), in trees; multiples of 64 (256-byte offsets)
function CAP: TIntArray; begin result := [2048, 4096, 12288, 32768]; end;

function LBASE: TIntArray;
begin
  result := [];
  var o := 0;
  var c := CAP;
  for var l := 0 to LODS - 1 do
  begin
    result.Add(o);
    o := o + c[l] * NVAR;
  end;
  result.Add(o);
end;

function vsub(const a, b: TVec): TVec; begin result := [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; end;
function vlen3(const a: TVec): Float; begin result := Hypot3(a[0], a[1], a[2]); end;
function vec(v: Variant): TVec; begin asm @result = @v; end; end;
function asVar(o: TObject): Variant; begin asm @result = @o; end; end;
function tileIdOf(t: Variant): TTileId; begin asm @result = (@t).id; end; end;

// a {latLon} object for runwaysIn (a JS function that cannot call Pascal methods)
function idObj(id: TTileId): Variant;
begin
  var ll := function (u, v: Float): Variant
    begin
      var q := id.latLon(u, v);
      asm @result = @q; end;
    end;
  var llv: Variant;
  asm @llv = @ll; end;
  result := O(['latLon', llv]);
end;

// the WGSL constants (JS consts())
function consts(const s: String): String;
begin
  var sb := SLOT_BITS;
  var c := CAP; var lb := LBASE;
  asm
    {
    @result = (@s).replaceAll('SLOT_BITSu', (@sb) + 'u').replace('CAP0u, CAP1u, CAP2u, CAP3u', (@c).map((x) => x + 'u').join(', ')).replace('LB0u, LB1u, LB2u, LB3u', (@lb).slice(0, 4).map((x) => x + 'u').join(', '));
    }
  end;
end;

function impSizes(code: String; sizes: Variant): String;
begin
  asm @result = (@code).replace('/*IMP_SIZES*/', (@sizes).map((x) => x.toFixed(3)).join(', ')); end;
end;

constructor TDetailLayer.Create(renderer: TRenderer; aworld: TWorld; opts: Variant);
begin
  if SLOT <> MAX_TREES then raise Exception.Create('tree slot size mismatch');
  r := renderer;
  world := aworld;
  &label := 'Detail';
  hasPrepare := true;
  hasDrawOpaque := true;
  hasDrawShadow := true;
  enabled := true;
  if not Truthy(opts) then opts := NewObj;
  buildingsOn := Truthy(Coalesce(opts.buildings, true));
  treesOn := Truthy(Coalesce(opts.trees, true));
  roadsOn := Truthy(Coalesce(opts.roads, true));
  carsOn := Truthy(Coalesce(opts.cars, true));
  hour := 12;
  range := JNum(Coalesce(opts.range, 1));
  treeDensity := JNum(Coalesce(opts.treeDensity, 1));
  treeFar := JNum(Coalesce(opts.treeFar, 3200));
  carRange := CAR_RANGE;
  carNear := CAR_NEAR;
  parkedRange := CAR_RANGE * 0.6;
  maxTiles := Min(Round(JNum(Coalesce(opts.maxTiles, 48))), 64);
  gen := 0;
  tiles := NewMap;
  frame := 0;
  inFlight := 0;
  done := NewArr;
  drawList := NewArr;
  roadDraw := NewArr;
  carDraws := NewArr;
  fallDraws := NewArr;
  stats := O(['tiles', 0, 'loading', 0, 'trees', 0, 'buildingVerts', 0, 'buildMs', 0]);
  falling := JNull;
  runwaysIn := JNull;
  treeDraw := false;
  workers := NewArr;
  var hc: Integer;
  asm @hc = (typeof navigator !== 'undefined' && navigator.hardwareConcurrency) || 4; end;
  var nw := Round(JNum(Coalesce(opts.workers, Min(3, Max(1, hc shr 2)))));
  for var i := 0 to nw - 1 do
  begin
    var w := SpawnWorker('detail');
    w.onmessage := procedure (e: Variant) begin onMessage(e.data); end;
    if Truthy(opts.imagery) then w.postMessage(O(['type', 'config', 'imagery', opts.imagery]));
    workers.push(w);
  end;
  nextW := 0;
  freeSlots := [];
  for var i := maxTiles - 1 downto 0 do freeSlots.Add(i);
  lastT := PerfNow;
  initGpu;
end;

// ---------------------------------------------------------------- GPU setup
procedure TDetailLayer.initGpu;
begin
  var d := r.device;
  var gl := r.globalsLayout;
  var targets := MAIN_TARGETS;
  var msaa := MSAA;
  var hdr := HDR; var depthF := DEPTH;
  var bv := BV; var tvw := TVW; var rv := RV; var cv := CV; var ci := CI;
  var goneN := GONE; var mt := maxTiles; var slot := SLOT; var nbucket := NBUCKET; var nvar := NVAR; var lods := LODS;
  var maxCars := MAX_CARS;
  var cap := CAP; var lbase := LBASE;
  var bCode := BUILDINGS_WGSL;
  var cullCode := consts(TREE_CULL_WGSL); var finCode := consts(TREE_FINISH_WGSL);
  var tm := buildTreeMeshes;
  var cm := buildCarModels;
  var g := NewObj;
  // buildings
  asm
    {
    const MSAA = @msaa, MAIN_TARGETS = @targets;
    const ms = { count: MSAA };
    const depth = { format: @depthF, depthWriteEnabled: true, depthCompare: 'greater' };
    (@g).ms = ms;
    (@g).depth = depth;
    (@g).bLayout = (@d).createBindGroupLayout({ entries: [{ binding: 0, visibility: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT, buffer: { type: 'uniform', hasDynamicOffset: true } }] });
    // every drawn tile's offset: buildings in slots 0.., roads from ROAD_SLOT on; one write a frame
    (@g).slotsU = (@d).createBuffer({ size: 256 * 256, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    (@g).slotsData = new Float32Array(256 * 64);
    // (the tile's offset and fade, and the anchors of its buildings brought down: GONE of them)
    (@g).sharedGroup = (@d).createBindGroup({ layout: (@g).bLayout, entries: [{ binding: 0, resource: { buffer: (@g).slotsU, size: 32 + (@goneN) * 16 } }] });
    // buildings brought down (sw.destruct), by tile key: footprint indices
    (@g).goneB = new Map();
    const bMod = (@d).createShaderModule({ code: @bCode, label: 'buildings' });
    const bVertex = {
      module: bMod,
      entryPoint: 'vs',
      buffers: [{
        arrayStride: (@bv) * 4,
        attributes: [
          { shaderLocation: 0, offset: 0, format: 'float32x3' },
          { shaderLocation: 1, offset: 12, format: 'snorm8x4' },
          { shaderLocation: 2, offset: 16, format: 'float32x2' },
          { shaderLocation: 3, offset: 24, format: 'unorm8x4' },
          { shaderLocation: 4, offset: 28, format: 'uint8x4' },
          { shaderLocation: 5, offset: 32, format: 'sint16x4' },
        ],
      }],
    };
    (@g).bVertex = bVertex;
    const bpl = (@d).createPipelineLayout({ bindGroupLayouts: [@gl, (@g).bLayout] });
    (@g).bpl = bpl;
    // Cull nothing: walls are wound either way round (the shader turns normals to the viewer).
    const prim = { topology: 'triangle-list', cullMode: 'none' };
    (@g).bPipe = (@d).createRenderPipeline({ label: 'buildings', layout: bpl, vertex: bVertex, fragment: { module: bMod, entryPoint: MSAA > 1 ? 'fs' : 'fs_dither', targets: MAIN_TARGETS }, primitive: prim, depthStencil: depth, multisample: MSAA > 1 ? { count: MSAA, alphaToCoverageEnabled: true } : { count: 1 } });
    (@g).bPipeWhole = (@d).createRenderPipeline({ label: 'buildings-whole', layout: bpl, vertex: bVertex, fragment: { module: bMod, entryPoint: 'fs_whole', targets: MAIN_TARGETS }, primitive: prim, depthStencil: depth, multisample: ms });
    }
  end;
  bLayout := g.bLayout;
  slotsU := g.slotsU;
  slotsData := g.slotsData;
  sharedGroup := g.sharedGroup;
  goneB := g.goneB;
  bPipe := g.bPipe;
  bPipeWhole := g.bPipeWhole;
  // (into the sun's shadow map, sw.render.renderer: the same vertices seen from the sun)
  bShadow := r.shadowPipeline('buildings', g.bpl, g.bVertex);

  // tree meshes, pool and lists
  treeMeshes := tm;
  asm
    {
    const NBUCKET = @nbucket, NVAR = @nvar, LODS = @lods, LBASE = @lbase;
    (@g).tVerts = (@d).createBuffer({ size: (@tm).verts.byteLength, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    (@d).queue.writeBuffer((@g).tVerts, 0, (@tm).verts);
    (@g).tIdx = (@d).createBuffer({ size: (@tm).idx.byteLength, usage: GPUBufferUsage.INDEX | GPUBufferUsage.COPY_DST });
    (@d).queue.writeBuffer((@g).tIdx, 0, (@tm).idx);
    (@g).pool = (@d).createBuffer({ size: (@mt) * (@slot) * 16, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
    (@g).slotBuf = (@d).createBuffer({ size: (@mt) * 16, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
    (@g).slotData = new Float32Array((@mt) * 4);
    (@g).counters = (@d).createBuffer({ size: NBUCKET * 4, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
    (@g).vis = (@d).createBuffer({ size: LBASE[LODS] * 4, usage: GPUBufferUsage.STORAGE });
    (@g).args = (@d).createBuffer({ size: NBUCKET * 20, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.INDIRECT | GPUBufferUsage.COPY_DST });
    const a = new Uint32Array(NBUCKET * 5);
    for (let v = 0; v < NVAR; v++)
      for (let l = 0; l < LODS; l++) {
        const m = (@tm).meshes[v * LODS + l], b = v * LODS + l;
        a.set([m.count, 0, m.first, m.base, 0], b * 5);
      }
    (@d).queue.writeBuffer((@g).args, 0, a);
    (@g).cullU = (@d).createBuffer({ size: 112, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    (@g).treeU = (@d).createBuffer({ size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    const cMod = (@d).createShaderModule({ code: @cullCode, label: 'tree-cull' });
    (@g).cullPipe = (@d).createComputePipeline({ label: 'tree-cull', layout: 'auto', compute: { module: cMod, entryPoint: 'cull' } });
    (@g).cullGroup = (@d).createBindGroup({
      layout: (@g).cullPipe.getBindGroupLayout(0),
      entries: [
        { binding: 0, resource: { buffer: (@g).cullU } },
        { binding: 1, resource: { buffer: (@g).pool } },
        { binding: 2, resource: { buffer: (@g).slotBuf } },
        { binding: 3, resource: { buffer: (@g).counters } },
        { binding: 4, resource: { buffer: (@g).vis } },
      ],
    });
    const fMod = (@d).createShaderModule({ code: @finCode, label: 'tree-finish' });
    (@g).finishPipe = (@d).createComputePipeline({ label: 'tree-finish', layout: 'auto', compute: { module: fMod, entryPoint: 'finish' } });
    (@g).finishGroup = (@d).createBindGroup({ layout: (@g).finishPipe.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer: (@g).counters } }, { binding: 1, resource: { buffer: (@g).args } }] });
    }
  end;
  tVerts := g.tVerts;
  tIdx := g.tIdx;
  pool := g.pool;
  slotBuf := g.slotBuf;
  slotData := g.slotData;
  counters := g.counters;
  vis := g.vis;
  args := g.args;
  cullU := g.cullU;
  treeU := g.treeU;
  cullPipe := g.cullPipe;
  cullGroup := g.cullGroup;
  finishPipe := g.finishPipe;
  finishGroup := g.finishGroup;

  // the far trees' pictures, baked once from the full models
  imp := bakeImpostors(d, tVerts, tIdx, treeMeshes, TVW);
  var treesCode := impSizes(consts(TREES_WGSL), imp.sizes);
  var fallCode := fallingTrees(treesCode);
  var impV := imp;
  asm
    {
    const MSAA = @msaa, MAIN_TARGETS = @targets, CAP = @cap, imp = @impV;
    (@g).impSamp = (@d).createSampler({ magFilter: 'linear', minFilter: 'linear', mipmapFilter: 'linear', addressModeU: 'clamp-to-edge', addressModeV: 'clamp-to-edge' });
    const tMod = (@d).createShaderModule({ code: @treesCode, label: 'trees' });
    (@g).tLayout = (@d).createBindGroupLayout({
      entries: [
        { binding: 0, visibility: GPUShaderStage.VERTEX, buffer: { type: 'read-only-storage' } },
        { binding: 1, visibility: GPUShaderStage.VERTEX, buffer: { type: 'read-only-storage' } },
        { binding: 2, visibility: GPUShaderStage.VERTEX, buffer: { type: 'read-only-storage', hasDynamicOffset: true } },
        { binding: 3, visibility: GPUShaderStage.VERTEX, buffer: { type: 'uniform' } },
        // the impostors' pictures (sw.detail.impostor)
        { binding: 4, visibility: GPUShaderStage.FRAGMENT, texture: { sampleType: 'float', viewDimension: '2d-array' } },
        { binding: 5, visibility: GPUShaderStage.FRAGMENT, texture: { sampleType: 'float', viewDimension: '2d-array' } },
        { binding: 6, visibility: GPUShaderStage.FRAGMENT, sampler: {} },
      ],
    });
    const tLay = (@d).createPipelineLayout({ bindGroupLayouts: [@gl, (@g).tLayout] });
    (@g).tLay = tLay;
    const tVertex = {
        module: tMod,
        entryPoint: 'vs',
        buffers: [{
          arrayStride: (@tvw) * 4,
          attributes: [
            { shaderLocation: 0, offset: 0, format: 'float32x3' },
            { shaderLocation: 1, offset: 12, format: 'snorm8x4' },
            { shaderLocation: 2, offset: 16, format: 'unorm8x4' },
            { shaderLocation: 3, offset: 20, format: 'unorm8x4' },
          ],
        }],
    };
    (@g).tVertex = tVertex;
    (@g).tPipe = (@d).createRenderPipeline({
      label: 'trees',
      layout: tLay,
      vertex: tVertex,
      fragment: { module: tMod, entryPoint: 'fs', targets: MAIN_TARGETS },
      primitive: { topology: 'triangle-list', cullMode: 'none' },
      depthStencil: (@g).depth,
      multisample: (@g).ms,
    });
    }
  end;
  impSamp := g.impSamp;
  tLayout := g.tLayout;
  tPipe := g.tPipe;
  tShadow := r.shadowPipeline('trees', g.tLay, g.tVertex);
  // falling trees (sw.destruct): the same shader, the instances from a small list of their own
  asm
    {
    const MAIN_TARGETS = @targets;
    const fMod2 = (@d).createShaderModule({ code: @fallCode, label: 'falling trees' });
    const fVertex = { ...(@g).tVertex, module: fMod2 };
    (@g).fVertex = fVertex;
    (@g).fPipe = (@d).createRenderPipeline({ label: 'falling trees', layout: (@g).tLay, vertex: fVertex, fragment: { module: fMod2, entryPoint: 'fs', targets: MAIN_TARGETS }, primitive: { topology: 'triangle-list', cullMode: 'none' }, depthStencil: (@g).depth, multisample: (@g).ms });
    }
  end;
  fPipe := g.fPipe;
  fShadow := r.shadowPipeline('falling trees', g.tLay, g.fVertex);
  fallCap := 512;
  var fc := fallCap;
  asm
    {
    const CAP = @cap, imp = @impV;
    (@g).fallBuf = (@d).createBuffer({ size: (@fc) * 32, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST, label: 'falling trees' });
    (@g).fallData = new ArrayBuffer((@fc) * 32);
    // one bind group per level: the list binding is as long as that level's lists
    (@g).tGroups = CAP.map((c) =>
      (@d).createBindGroup({
        layout: (@g).tLayout,
        entries: [
          { binding: 0, resource: { buffer: (@g).pool } },
          { binding: 1, resource: { buffer: (@g).slotBuf } },
          { binding: 2, resource: { buffer: (@g).vis, size: c * 4 } },
          { binding: 3, resource: { buffer: (@g).treeU } },
          { binding: 4, resource: imp.texA.createView({ dimension: '2d-array' }) },
          { binding: 5, resource: imp.texB.createView({ dimension: '2d-array' }) },
          { binding: 6, resource: (@g).impSamp },
        ],
      }),
    );
    (@g).fGroup = (@d).createBindGroup({
      layout: (@g).tLayout,
      entries: [
        { binding: 0, resource: { buffer: (@g).fallBuf } },
        { binding: 1, resource: { buffer: (@g).slotBuf } },
        { binding: 2, resource: { buffer: (@g).vis, size: CAP[0] * 4 } },
        { binding: 3, resource: { buffer: (@g).treeU } },
        { binding: 4, resource: imp.texA.createView({ dimension: '2d-array' }) },
        { binding: 5, resource: imp.texB.createView({ dimension: '2d-array' }) },
        { binding: 6, resource: (@g).impSamp },
      ],
    });
    }
  end;
  fallBuf := g.fallBuf;
  fallData := g.fallData;
  fallDraws := NewArr;
  falling := JNull;
  tGroups := g.tGroups;
  fGroup := g.fGroup;
  // roads: blended over the terrain, no depth writes; cars: one shared model buffer, instances per frame
  var rCode := ROADS_WGSL; var cCode := CARS_WGSL;
  asm
    {
    const MAIN_TARGETS = @targets;
    (@g).rLayout = (@g).bLayout;
    const rMod = (@d).createShaderModule({ code: @rCode, label: 'roads' });
    (@g).rPipe = (@d).createRenderPipeline({
      label: 'roads',
      layout: (@d).createPipelineLayout({ bindGroupLayouts: [@gl, (@g).rLayout] }),
      vertex: {
        module: rMod,
        entryPoint: 'vs',
        buffers: [{
          arrayStride: (@rv) * 4,
          attributes: [
            { shaderLocation: 0, offset: 0, format: 'float32x3' },
            { shaderLocation: 1, offset: 12, format: 'float32x4' },
            { shaderLocation: 2, offset: 28, format: 'float32' },
          ],
        }],
      },
      fragment: {
        module: rMod,
        entryPoint: 'fs',
        targets: [
          { format: @hdr, blend: { color: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha', operation: 'add' }, alpha: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha', operation: 'add' } } },
          { format: MAIN_TARGETS[1].format, writeMask: 0 },
        ],
      },
      primitive: { topology: 'triangle-list', cullMode: 'none' },
      depthStencil: { format: @depthF, depthWriteEnabled: false, depthCompare: 'greater' },
      multisample: (@g).ms,
    });
    (@g).carMeshes = (@cm).meshes;
    (@g).cVerts = (@d).createBuffer({ size: (@cm).verts.byteLength, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    (@d).queue.writeBuffer((@g).cVerts, 0, (@cm).verts);
    (@g).cIdx = (@d).createBuffer({ size: (@cm).idx.byteLength, usage: GPUBufferUsage.INDEX | GPUBufferUsage.COPY_DST });
    (@d).queue.writeBuffer((@g).cIdx, 0, (@cm).idx);
    (@g).cInst = (@d).createBuffer({ size: (@maxCars) * (@ci) * 4, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    (@g).cInstData = new Float32Array((@maxCars) * (@ci));
    const cMod2 = (@d).createShaderModule({ code: @cCode, label: 'cars' });
    (@g).cPipe = (@d).createRenderPipeline({
      label: 'cars',
      layout: (@d).createPipelineLayout({ bindGroupLayouts: [@gl] }),
      vertex: {
        module: cMod2,
        entryPoint: 'vs',
        buffers: [
          {
            arrayStride: (@cv) * 4,
            attributes: [
              { shaderLocation: 0, offset: 0, format: 'float32x3' },
              { shaderLocation: 1, offset: 12, format: 'float32x3' },
              { shaderLocation: 2, offset: 24, format: 'float32x4' },
            ],
          },
          {
            arrayStride: (@ci) * 4,
            stepMode: 'instance',
            attributes: [
              { shaderLocation: 3, offset: 0, format: 'float32x4' },
              { shaderLocation: 4, offset: 16, format: 'float32x4' },
              { shaderLocation: 5, offset: 32, format: 'float32x4' },
            ],
          },
        ],
      },
      fragment: { module: cMod2, entryPoint: 'fs', targets: MAIN_TARGETS },
      primitive: { topology: 'triangle-list', cullMode: 'none' },
      depthStencil: (@g).depth,
      multisample: (@g).ms,
    });
    }
  end;
  rLayout := g.rLayout;
  rPipe := g.rPipe;
  carMeshes := g.carMeshes;
  cVerts := g.cVerts;
  cIdx := g.cIdx;
  cInst := g.cInst;
  cInstData := g.cInstData;
  carDraws := NewArr;
  carTick := 0;
  cPipe := g.cPipe;
end;

// ---------------------------------------------------------------- workers
procedure TDetailLayer.onMessage(m: Variant);
begin
  if not SameValue(m.&type, 'detail') then exit;
  inFlight := inFlight - 1;
  done.push(m);
end;

function bufFor(d, data: Variant; usage: Integer): Variant;
begin
  result := d.createBuffer(O(['size', data.byteLength, 'usage', usage or BU_COPY_DST]));
  d.queue.writeBuffer(result, 0, data);
end;

procedure TDetailLayer.upload(t, data: Variant);
begin
  var d := r.device;
  t.center := data.center;
  t.radius := data.radius;
  if ArrLen(data.fpMeta) > 0 then t.fp := O(['meta', data.fpMeta, 'ring', data.fpRing]) else t.fp := JNull;
  applyGone(t);
  stats.buildMs := data.ms;
  if ArrLen(data.idx) > 0 then
  begin
    var vbuf := bufFor(d, data.verts, BU_VERTEX);
    var ibuf := bufFor(d, data.idx, BU_INDEX);
    t.gpu := O(['vbuf', vbuf, 'ibuf', ibuf, 'nMain', data.nMain, 'nNear', data.nNear, 'nIdx', ArrLen(data.idx), 'nVerts', ArrLen(data.verts) / BV]);
  end;
  if Truthy(data.roadIdx) and (ArrLen(data.roadIdx) > 0) then
  begin
    var vbuf := bufFor(d, data.roadVerts, BU_VERTEX);
    var ibuf := bufFor(d, data.roadIdx, BU_INDEX);
    t.roads := O(['vbuf', vbuf, 'ibuf', ibuf, 'n', ArrLen(data.roadIdx)]);
  end;
  // the lane graph and its cars (spawned once the tile comes near), the parked cars
  if Truthy(data.net) and (ArrLen(data.net.paths) > 0) then t.net := linkNet(data.net) else t.net := JNull;
  t.cars := JNull;
  if Truthy(data.parked) and (ArrLen(data.parked) > 0) then t.parked := data.parked else t.parked := JNull;
  var c := vec(data.center);
  var l := Hypot3(c[0], c[1], c[2]);
  if not ((l > 0) or (l < 0)) then l := 1;
  t.up := V3(c[0] / l, c[1] / l, c[2] / l);
  if Truthy(data.nTrees) and (freeSlots.Length > 0) then
  begin
    t.slot := freeSlots.Pop;
    t.nTrees := data.nTrees;
    d.queue.writeBuffer(pool, JNum(t.slot) * SLOT * 16, data.trees);
    // (kept for the aircraft to run into: treesNear)
    t.treeData := data.trees;
  end;
end;

procedure TDetailLayer.release(t: Variant);
begin
  if Truthy(t.roads) then
  begin
    t.roads.vbuf.destroy();
    t.roads.ibuf.destroy();
    t.roads := JNull;
  end;
  t.cars := JNull;
  if Truthy(t.gpu) then
  begin
    t.gpu.vbuf.destroy();
    t.gpu.ibuf.destroy();
    t.gpu := JNull;
  end;
  if not IsUndef(t.slot) then
  begin
    freeSlots.Add(Round(JNum(t.slot)));
    t.slot := Undefined;
  end;
end;

procedure TDetailLayer.rebuild;
begin
  gen := gen + 1;
  var vs: Variant;
  var tl := tiles;
  asm @vs = [...(@tl).values()]; end;
  for var i := 0 to ArrLen(vs) - 1 do release(vs[i]);
  tiles.clear();
end;

// ---------------------------------------------------------------- per frame
procedure TDetailLayer.prepare(f: Variant);
begin
  frame := frame + 1;
  var now := PerfNow;
  var dt := Min((now - lastT) / 1000, 0.25);
  lastT := now;
  var cam := vec(f.cam);
  // finished tiles, two a frame
  var n := 0;
  while (n < 2) and (ArrLen(done) > 0) do
  begin
    n := n + 1;
    var m := done.shift();
    var t := tiles.get(m.key);
    if not Truthy(t) or not SameValue(t.state, 'loading') or (JNum(Coalesce(m.gen, 0)) <> gen) then continue;
    if not Truthy(m.ok) then
    begin
      t.state := 'failed';
      t.failedAt := frame;
      var mk := m.key; var me := m.error;
      asm console.warn('detail tile', @mk, @me); end;
      continue;
    end;
    t.state := 'ready';
    t.shown := 0;
    upload(t, m.data);
  end;

  var ll := posToLla(cam);
  var clat := ll[0]; var clon := ll[1]; var calt := ll[2];
  var g: Variant := JNull;
  if Assigned(world) then g := world.ground(clat, clon);
  var gh: Float := 0;
  if Truthy(g) then gh := JNum(g.h);
  var agl := calt - gh;
  var want := NewSet;
  if (buildingsOn or treesOn or roadsOn) and (agl < 7000) and (Abs(clat) < 1.45) then
  begin
    var c := TTileId.at(clat, clon, DATA_ZOOM);
    var w := c.widthM;
    var reach := Min(2600 + Max(agl, 0) * 0.5, 4500) * range;
    var nn := Ceil(reach / w);
    var size := 1 shl DATA_ZOOM;
    var candD: TFloatArray := []; var candId: array of TTileId := [];
    for var dy := -nn to nn do
      for var dx := -nn to nn do
      begin
        var x := (((c.x + dx) mod size) + size) mod size; var y := c.y + dy;
        if (y < 0) or (y >= size) then continue;
        var id := TTileId.Create(DATA_ZOOM, x, y);
        var cl := id.latLon(0.5, 0.5);
        var dd := vlen3(vsub(llaToPos(cl[0], cl[1], gh), cam));
        if dd > reach + w then continue;
        candD.Add(dd);
        candId.Add(id);
      end;
    var byD: TIntArray := [];
    for var i := 0 to candD.Length - 1 do byD.Add(i);
    asm (@byD).sort((a, b) => (@candD)[a] - (@candD)[b]); end;
    for var k := 0 to Min(byD.Length, maxTiles) - 1 do
    begin
      var id := candId[byD[k]];
      var key := id.key;
      want.add(key);
      var t := tiles.get(key);
      if not Truthy(t) then
      begin
        if inFlight >= ArrLen(workers) * 2 then continue;
        t := O(['state', 'loading', 'id', asVar(id), 'key', key, 'lastUsed', frame]);
        tiles.set(key, t);
        inFlight := inFlight + 1;
        var rw: Variant := JNull;
        if Truthy(runwaysIn) then
        begin
          var rf := runwaysIn; var io := idObj(id);
          asm @rw = (@rf)(@io); end;
        end;
        if not Truthy(rw) then rw := NewArr;
        workers[nextW mod ArrLen(workers)].postMessage(O(['type', 'detail', 'key', key, 'gen', gen, 'z', id.z, 'x', id.x, 'y', id.y,
          'opts', O(['buildings', true, 'trees', true, 'treeDensity', treeDensity, 'rwys', rw])]));
        nextW := nextW + 1;
      end
      else
      begin
        t.lastUsed := frame;
        if SameValue(t.state, 'failed') and (frame - JNum(t.failedAt) > 600) then tiles.delete(key);
      end;
    end;
  end;
  // evict what is no longer wanted (a little hysteresis), and past the budget
  var ents: Variant;
  var tl := tiles;
  asm @ents = [...(@tl)]; end;
  for var i := 0 to ArrLen(ents) - 1 do
  begin
    var k := ents[i][0]; var t := ents[i][1];
    if SameValue(t.state, 'loading') then continue;
    if not Truthy(want.has(k)) and (JNum(t.lastUsed) < frame - 120) then
    begin
      release(t);
      tiles.delete(k);
    end;
  end;
  var ready := NewArr;
  asm @ready = [...(@tl).values()].filter((t) => t.state === 'ready'); end;
  if ArrLen(ready) > maxTiles + 8 then
  begin
    asm (@ready).sort((a, b) => a.lastUsed - b.lastUsed); end;
    var drop := ArrLen(ready) - maxTiles - 8;
    for var i := 0 to drop - 1 do
    begin
      release(ready[i]);
      tiles.delete(ready[i].key);
    end;
    asm @ready = (@ready).filter((t) => (@tl).has(t.key)); end;
  end;

  // what to draw
  var fr := TFrustum.Create(f.viewProj);
  var d := r.device;
  drawList := NewArr;
  slotData.fill(0);
  var trees: Float := 0; var bverts: Float := 0;
  var bfar := BFAR;
  for var i := 0 to ArrLen(ready) - 1 do
  begin
    var t := ready[i];
    t.shown := Min(JNum(Coalesce(t.shown, 0)) + dt, 1);
    var rel := vsub(vec(t.center), cam);
    if not IsUndef(t.slot) and treesOn then
    begin
      slotData.set([rel[0], rel[1], rel[2], JNum(t.nTrees)], JNum(t.slot) * 4);
      trees := trees + JNum(t.nTrees);
    end;
    if not Truthy(t.gpu) or not buildingsOn then continue;
    bverts := bverts + JNum(t.gpu.nVerts);
    var rad := JNum(t.radius);
    if not fr.sphere(rel, rad) then continue;
    var dist := vlen3(rel);
    var fade := JNum(t.shown);
    var slot := ArrLen(drawList);
    if slot >= 128 then continue;
    var goneL := Coalesce(t.goneA, NewArr);
    var ng := Min(ArrLen(goneL), GONE);
    slotsData.set([rel[0], rel[1], rel[2], 0, fade, ng, 0, 0], slot * 64);
    for var gi := 0 to ng - 1 do slotsData.set(goneL[ArrLen(goneL) - 1 - gi], slot * 64 + 8 + gi * 4);
    drawList.push(O(['slot', slot, 't', t,
      'near', dist - rad < bfar[1] + 250,
      'far', dist + rad > bfar[0] - 250,
      // the dissolve pipeline only where some of the tile is in the change-over band, or it is fading in
      'nearWhole', (fade >= 1) and (dist + rad < bfar[0]),
      'farWhole', (fade >= 1) and (dist - rad > bfar[1])]));
  end;
  // roads
  roadDraw := NewArr;
  if roadsOn then
    for var i := 0 to ArrLen(ready) - 1 do
    begin
      var t := ready[i];
      if not Truthy(t.roads) then continue;
      var rel := vsub(vec(t.center), cam);
      if not fr.sphere(rel, JNum(t.radius)) then continue;
      var slot := 128 + ArrLen(roadDraw);
      if slot >= 256 then continue;
      slotsData.set([rel[0], rel[1], rel[2], 0, JNum(t.shown), 0, 0, 0], slot * 64);
      roadDraw.push(O(['vbuf', t.roads.vbuf, 'ibuf', t.roads.ibuf, 'n', t.roads.n, 'slot', slot]));
    end;
  var used := 0;
  if ArrLen(drawList) > 0 then used := ArrLen(drawList);
  if ArrLen(roadDraw) > 0 then used := Max(used, 128 + ArrLen(roadDraw));
  if used > 0 then d.queue.writeBuffer(slotsU, 0, slotsData, 0, used * 64);
  prepareCars(ready, cam, dt, fr);
  stats.tiles := ArrLen(ready);
  stats.loading := inFlight + ArrLen(done);
  stats.trees := trees;
  stats.buildingVerts := bverts;

  // trees: cull and sort into lists on the GPU
  treeDraw := treesOn and (trees > 0);
  prepareFalling(cam);
  if treeDraw then
  begin
    d.queue.writeBuffer(slotBuf, 0, slotData);
    var u := F32(28);
    for var i := 0 to fr.planes.Length - 1 do u.set(fr.planes[i], i * 4);
    var ld := LOD_DIST;
    u.set([ld[0], ld[1], ld[2], treeFar], 16);
    var nv := NVAR;
    asm new Uint32Array((@u).buffer, 80, 4).set([@nv, 0, 0, 0]); end;
    d.queue.writeBuffer(cullU, 0, u);
    var tt: Float;
    asm @tt = (@f).time % 3600; end;
    d.queue.writeBuffer(treeU, 0, F32(Variant([treeFar, tt, 0.0, 0.0])));
    var enc := d.createCommandEncoder(O(['label', 'tree-cull']));
    enc.clearBuffer(counters);
    var cp := enc.beginComputePass();
    cp.setPipeline(cullPipe);
    cp.setBindGroup(0, cullGroup);
    cp.dispatchWorkgroups(SLOT div 64, maxTiles);
    cp.setPipeline(finishPipe);
    cp.setBindGroup(0, finishGroup);
    cp.dispatchWorkgroups(Ceil(NBUCKET / 128));
    cp.&end();
    d.queue.submit(Arr([enc.finish()]));
  end;
end;

function carTileSeed(x, y: Integer): Integer;
begin
  asm @result = (Math.imul(@x, 73856093) ^ Math.imul(@y, 19349663)) >>> 0; end;
end;

function respawnSeed(tick: Integer; rank: Float): Integer;
begin
  asm @result = (Math.imul(@tick, 2654435761) ^ Math.floor((@rank) * 1e9)) >>> 0; end;
end;

function asCar(v: Variant): TCar; begin asm @result = @v; end; end;

procedure TDetailLayer.prepareCars(ready: Variant; const cam: TVec; dt: Float; fr: TFrustum);
var
  buckets: Variant;
  total: Integer;

  procedure put(const rel, fwd: TVec; model: Integer; const col: TVec; lit: Float);
  begin
    if total >= MAX_CARS then exit;
    var dist := vlen3(rel);
    if (dist > carRange) or not fr.sphere(rel, 8) then exit;
    var b := model;
    if dist > carNear then b := b + N_MODELS;
    buckets[b].push(Arr([Variant(rel), Variant(fwd), Variant(col), lit]));
    total := total + 1;
  end;

begin
  carDraws := NewArr;
  if not carsOn then exit;
  carTick := carTick + 1;
  var h := hour;
  var hm: Float;
  asm @hm = (((@h) % 24) + 24) % 24; end;
  var busy := activity(hm);
  var lights: Float := 0;
  if (hour < 7.5) or (hour > 18.5) then lights := 1;
  // instances by bucket: model (0..7) + 8 for the far stand-in
  buckets := NewArr;
  for var i := 0 to 2 * N_MODELS - 1 do buckets.push(NewArr);
  total := 0;
  for var i := 0 to ArrLen(ready) - 1 do
  begin
    var t := ready[i];
    var rel := vsub(vec(t.center), cam);
    var dist := vlen3(rel) - JNum(t.radius);
    if dist > carRange then continue;
    if Truthy(t.net) and (dist < carRange + 400) then
    begin
      var id := tileIdOf(t);
      if not Truthy(t.cars) then
      begin
        t.cars := spawn(t.net, carTileSeed(id.x, id.y), 520);
        t.carShare := 1;
      end;
      var up := vec(t.up);
      var exits := step(t.net, t.cars, dt, up, carTick);
      // (cars that leave the tile come back somewhere on its own roads)
      for var k := 0 to ArrLen(exits) - 1 do
      begin
        var car := asCar(exits[k].car);
        respawn(t.net, car, respawnSeed(carTick, car.rank));
        car.shift := [0.0, 0.0, 0.0];
        t.cars.push(exits[k].car);
      end;
      // fewer cars at night: the ones ranked above the day's activity stay home
      for var k := 0 to ArrLen(t.cars) - 1 do
      begin
        var c := asCar(t.cars[k]);
        if c.rank > busy then continue;
        var pf := carPose(t.net, c, up);
        var p := vec(pf[0]); var fw := vec(pf[1]);
        put([rel[0] + p[0] + c.shift[0], rel[1] + p[1] + c.shift[1], rel[2] + p[2] + c.shift[2]], fw, c.model, c.col, lights);
      end;
    end;
    if Truthy(t.parked) and (dist < parkedRange) then
    begin
      var pk := t.parked;
      var j := 0;
      while j < ArrLen(pk) do
      begin
        put([rel[0] + JNum(pk[j]), rel[1] + JNum(pk[j + 1]), rel[2] + JNum(pk[j + 2])], [JNum(pk[j + 3]), JNum(pk[j + 4]), JNum(pk[j + 5])], Round(JNum(pk[j + 6])),
          [JNum(pk[j + 7]), JNum(pk[j + 8]), JNum(pk[j + 9])], 0);
        j := j + 10;
      end;
    end;
  end;
  if total = 0 then exit;
  var &out := cInstData;
  var oi := 0;
  for var b := 0 to ArrLen(buckets) - 1 do
  begin
    var list := buckets[b];
    if ArrLen(list) = 0 then continue;
    var first := oi div CI;
    for var k := 0 to ArrLen(list) - 1 do
    begin
      var e := list[k];
      var rel := vec(e[0]); var fw := vec(e[1]); var col := vec(e[2]); var lit := JNum(e[3]);
      &out.set([rel[0], rel[1], rel[2], lit, fw[0], fw[1], fw[2], 0, col[0], col[1], col[2], 1], oi);
      oi := oi + CI;
    end;
    carDraws.push(O(['mesh', carMeshes[b], 'first', first, 'n', ArrLen(list)]));
  end;
  r.device.queue.writeBuffer(cInst, 0, &out, 0, oi);
  stats.cars := total;
end;

procedure TDetailLayer.prepareFalling(const cam: TVec);
begin
  fallDraws := NewArr;
  if not Truthy(falling) then exit;
  var ft: TFallTrees;
  var fv := falling;
  asm @ft = @fv; end;
  var L := ft.list;
  if not treesOn or not Truthy(L) or (ArrLen(L) = 0) then exit;
  var near := NewArr;
  for var i := 0 to ArrLen(L) - 1 do
  begin
    var t := L[i];
    var dx := JNum(t.pos[0]) - cam[0]; var dy := JNum(t.pos[1]) - cam[1]; var dz := JNum(t.pos[2]) - cam[2];
    if dx * dx + dy * dy + dz * dz < 3200 * 3200 then near.push(t);
  end;
  asm (@near).sort((a, b) => a.variant - b.variant); end;
  var n := Min(ArrLen(near), fallCap);
  var fd := fallData;
  var c0 := cam[0]; var c1 := cam[1]; var c2 := cam[2];
  var fdr := fallDraws;
  asm
    {
    const f = new Float32Array(@fd), u = new Uint32Array(@fd);
    for (let i = 0; i < (@n); i++) {
      const t = (@near)[i], o = i * 8;
      f[o] = t.pos[0] - (@c0);
      f[o + 1] = t.pos[1] - (@c1);
      f[o + 2] = t.pos[2] - (@c2);
      u[o + 3] = t.k;
      // (a hair of lean even before it moves)
      const a = Math.max(t.ang, 0.012);
      f[o + 4] = t.dir[0] * a;
      f[o + 5] = t.dir[1] * a;
      u[o + 6] = t.id;
      f[o + 7] = 0;
      const prev = (@fdr)[(@fdr).length - 1];
      if (prev && prev.variant === t.variant) prev.n++;
      else (@fdr).push({ variant: t.variant, first: i, n: 1 });
    }
    }
  end;
  if n > 0 then r.device.queue.writeBuffer(fallBuf, 0, fallData, 0, n * 32);
end;

procedure TDetailLayer.drawFalling(pass, pipe: Variant);
begin
  if ArrLen(fallDraws) = 0 then exit;
  pass.setPipeline(pipe);
  pass.setVertexBuffer(0, tVerts);
  pass.setIndexBuffer(tIdx, 'uint32');
  pass.setBindGroup(1, fGroup, Arr([0]));
  for var i := 0 to ArrLen(fallDraws) - 1 do
  begin
    var dr := fallDraws[i];
    var m := treeMeshes.meshes[JNum(dr.variant) * LODS];
    pass.drawIndexed(m.count, dr.n, m.first, m.base, dr.first);
  end;
end;

procedure TDetailLayer.drawShadow(pass: Variant; c: Integer; f: Variant);
begin
  if buildingsOn and Truthy(drawList) and (ArrLen(drawList) > 0) then
  begin
    pass.setPipeline(bShadow);
    for var i := 0 to ArrLen(drawList) - 1 do
    begin
      var dr := drawList[i];
      var g := dr.t.gpu;
      if not Truthy(g) then continue;
      pass.setBindGroup(1, sharedGroup, Arr([JNum(dr.slot) * 256]));
      pass.setVertexBuffer(0, g.vbuf);
      pass.setIndexBuffer(g.ibuf, 'uint32');
      if Truthy(dr.near) and (JNum(g.nNear) > 0) then pass.drawIndexed(g.nNear, 1, 0, 0, 0);
      if Truthy(dr.far) and (JNum(g.nIdx) > JNum(g.nNear)) then pass.drawIndexed(JNum(g.nIdx) - JNum(g.nNear), 1, g.nNear, 0, 1);
    end;
  end;
  if treeDraw and (c < 1) then
  begin
    pass.setPipeline(tShadow);
    pass.setVertexBuffer(0, tVerts);
    pass.setIndexBuffer(tIdx, 'uint32');
    var cap := CAP; var lb := LBASE;
    for var l := 0 to LODS - 1 do
      for var v := 0 to NVAR - 1 do
      begin
        pass.setBindGroup(1, tGroups[l], Arr([(lb[l] + v * cap[l]) * 4]));
        pass.drawIndexedIndirect(args, (v * LODS + l) * 20);
      end;
  end;
  if c < 1 then drawFalling(pass, fShadow);
end;

procedure TDetailLayer.drawOpaque(pass, f: Variant);
begin
  if Truthy(roadDraw) and (ArrLen(roadDraw) > 0) then
  begin
    pass.setPipeline(rPipe);
    for var i := 0 to ArrLen(roadDraw) - 1 do
    begin
      var rd := roadDraw[i];
      pass.setBindGroup(1, sharedGroup, Arr([JNum(rd.slot) * 256]));
      pass.setVertexBuffer(0, rd.vbuf);
      pass.setIndexBuffer(rd.ibuf, 'uint32');
      pass.drawIndexed(rd.n);
    end;
  end;
  if ArrLen(carDraws) > 0 then
  begin
    pass.setPipeline(cPipe);
    pass.setVertexBuffer(0, cVerts);
    pass.setVertexBuffer(1, cInst);
    pass.setIndexBuffer(cIdx, 'uint32');
    for var i := 0 to ArrLen(carDraws) - 1 do
    begin
      var dr := carDraws[i];
      pass.drawIndexed(dr.mesh.count, dr.n, dr.mesh.first, dr.mesh.base, dr.first);
    end;
  end;
  if buildingsOn and (ArrLen(drawList) > 0) then
  begin
    // whole (no dissolve) draws first, so they fill the depth buffer early
    for var wi := 0 to 1 do
    begin
      var whole := wi = 0;
      if whole then pass.setPipeline(bPipeWhole) else pass.setPipeline(bPipe);
      for var i := 0 to ArrLen(drawList) - 1 do
      begin
        var dr := drawList[i];
        var g := dr.t.gpu;
        var nOk := Truthy(dr.near) and (JNum(g.nNear) > 0) and (Truthy(dr.nearWhole) = whole);
        var fOk := Truthy(dr.far) and (JNum(g.nIdx) > JNum(g.nNear)) and (Truthy(dr.farWhole) = whole);
        if not nOk and not fOk then continue;
        pass.setBindGroup(1, sharedGroup, Arr([JNum(dr.slot) * 256]));
        pass.setVertexBuffer(0, g.vbuf);
        pass.setIndexBuffer(g.ibuf, 'uint32');
        if nOk then pass.drawIndexed(g.nNear, 1, 0, 0, 0);
        if fOk then pass.drawIndexed(JNum(g.nIdx) - JNum(g.nNear), 1, g.nNear, 0, 1);
      end;
    end;
  end;
  if treeDraw then
  begin
    pass.setPipeline(tPipe);
    pass.setVertexBuffer(0, tVerts);
    pass.setIndexBuffer(tIdx, 'uint32');
    var cap := CAP; var lb := LBASE;
    for var l := 0 to LODS - 1 do
      for var v := 0 to NVAR - 1 do
      begin
        pass.setBindGroup(1, tGroups[l], Arr([(lb[l] + v * cap[l]) * 4]));
        pass.drawIndexedIndirect(args, (v * LODS + l) * 20);
      end;
  end;
  drawFalling(pass, fPipe);
end;

// ---------------------------------------------------------------- queries
function hasIn(s: Variant; i: Integer): Boolean;
begin
  asm @result = !!(@s) && (@s).has(@i); end;
end;

function TDetailLayer.building(lat, lon: Float): Variant;
begin
  result := JNull;
  var id := TTileId.at(lat, lon, DATA_ZOOM);
  var t := tiles.get(id.key);
  if not Truthy(t) or not SameValue(t.state, 'ready') or not Truthy(t.fp) then exit;
  var uv := id.frac(lat, lon);
  var u := uv[0]; var v := uv[1];
  var meta := t.fp.meta; var ring := t.fp.ring;
  var i := 0;
  while i < ArrLen(meta) do
  begin
    var ii := i;
    i := i + FP;
    if (u < JNum(meta[ii])) or (u > JNum(meta[ii + 2])) or (v < JNum(meta[ii + 1])) or (v > JNum(meta[ii + 3])) then continue;
    if hasIn(t.gone, ii div FP) then continue;
    var s := Round(JNum(meta[ii + 6])); var n := Round(JNum(meta[ii + 7]));
    var rr: TVecArray := [];
    for var k := 0 to n - 1 do rr.Add([JNum(ring[(s + k) * 2]), JNum(ring[(s + k) * 2 + 1])]);
    if pointInRing([u, v], rr) then exit(O(['base', meta[ii + 4], 'top', meta[ii + 5], 'tile', t, 'idx', ii div FP]));
  end;
end;

function colOf(x: Integer): TVec; begin result := [(x shr 16) and 255, (x shr 8) and 255, x and 255]; end;

function TDetailLayer.footprint(tile: Variant; idx: Integer): Variant;
begin
  result := JNull;
  var t := tile;
  if not Truthy(t.fp) then exit;
  var m := t.fp.meta; var oo := idx * FP;
  if oo >= ArrLen(m) then exit;
  var s := Round(JNum(m[oo + 6])); var n := Round(JNum(m[oo + 7])); var base := JNum(m[oo + 4]);
  var id := tileIdOf(t);
  var ring := NewArr;
  var c: TVec := [0.0, 0.0, 0.0];
  for var k := 0 to n - 1 do
  begin
    var ll := id.latLon(JNum(t.fp.ring[(s + k) * 2]), JNum(t.fp.ring[(s + k) * 2 + 1]));
    var p := llaToPos(ll[0], ll[1], base);
    ring.push(p);
    c := [c[0] + p[0] / n, c[1] + p[1] / n, c[2] + p[2] / n];
  end;
  result := O(['ring', ring, 'base', base, 'top', m[oo + 5], 'wall', colOf(Round(JNum(m[oo + 11]))), 'roof', colOf(Round(JNum(m[oo + 12]))), 'centre', c]);
end;

function TDetailLayer.buildingsNear(p: Variant; r: Float): Variant;
begin
  var pv := vec(p);
  var &out := NewArr;
  var ll := posToLla(pv);
  var c := TTileId.at(ll[0], ll[1], DATA_ZOOM);
  var size := 1 shl DATA_ZOOM;
  for var dy := -1 to 1 do
    for var dx := -1 to 1 do
    begin
      var x := (((c.x + dx) mod size) + size) mod size; var y := c.y + dy;
      var t := tiles.get(IntToStr(DATA_ZOOM) + '/' + IntToStr(x) + '/' + IntToStr(y));
      if not Truthy(t) or not SameValue(t.state, 'ready') or not Truthy(t.fp) then continue;
      var id := tileIdOf(t);
      var m := t.fp.meta;
      var oo := 0;
      while oo < ArrLen(m) do
      begin
        if not hasIn(t.gone, oo div FP) then
        begin
          var la := id.latLon((JNum(m[oo]) + JNum(m[oo + 2])) / 2, (JNum(m[oo + 1]) + JNum(m[oo + 3])) / 2);
          var q := llaToPos(la[0], la[1], JNum(m[oo + 4]));
          var d := Hypot3(q[0] - pv[0], q[1] - pv[1], q[2] - pv[2]);
          if d < r then &out.push(O(['tile', t, 'idx', oo div FP, 'd', d]));
        end;
        oo := oo + FP;
      end;
    end;
  asm (@out).sort((a, b) => a.d - b.d); end;
  result := &out;
end;

procedure TDetailLayer.knockDown(tile: Variant; idx: Integer);
begin
  var t := tile;
  var st := goneB.get(t.key);
  if not Truthy(st) then
  begin
    st := NewSet;
    goneB.set(t.key, st);
  end;
  st.add(idx);
  applyGone(t);
end;

procedure TDetailLayer.applyGone(t: Variant);
begin
  var st := goneB.get(t.key);
  if not Truthy(st) or not Truthy(t.fp) then exit;
  var fpv := FP;
  asm
    {
    (@t).gone = new Set(@st);
    (@t).goneA = [...(@st)].map((i) => [(@t).fp.meta[i * (@fpv) + 8], (@t).fp.meta[i * (@fpv) + 9], (@t).fp.meta[i * (@fpv) + 10], 1]);
    }
  end;
end;

function TDetailLayer.treesNear(p: Variant; r: Float): Variant;
begin
  var pv := vec(p);
  var &out := NewArr;
  var ll := posToLla(pv);
  var c := TTileId.at(ll[0], ll[1], DATA_ZOOM);
  var size := 1 shl DATA_ZOOM;
  var pl := Hypot3(pv[0], pv[1], pv[2]);
  var up: TVec := [pv[0] / pl, pv[1] / pl, pv[2] / pl];
  var dims := treeMeshes.dims;
  for var dy := -1 to 1 do
    for var dx := -1 to 1 do
    begin
      var x := (((c.x + dx) mod size) + size) mod size; var y := c.y + dy;
      if (y < 0) or (y >= size) then continue;
      var t := tiles.get(IntToStr(DATA_ZOOM) + '/' + IntToStr(x) + '/' + IntToStr(y));
      if not Truthy(t) or not SameValue(t.state, 'ready') or not Truthy(t.treeData) then continue;
      var tc := vec(t.center);
      var lp: TVec := [pv[0] - tc[0], pv[1] - tc[1], pv[2] - tc[2]];
      if Hypot3(lp[0], lp[1], lp[2]) > JNum(Coalesce(t.radius, 2000)) + r + 60 then continue;
      var a := t.treeData;
      var u32: Variant;
      asm @u32 = new Uint32Array((@a).buffer, (@a).byteOffset, (@a).length); end;
      // (the trees bucketed in 40 m cells of the tile's east/north plane, built on the first query)
      if not Truthy(t.treeGrid) then
      begin
        var en := enu(tc);
        var e := en[0]; var nn := en[1];
        var g := NewMap;
        for var i := 0 to Round(JNum(t.nTrees)) - 1 do
        begin
          var oo := i * 4;
          var ax := JNum(a[oo]); var ay := JNum(a[oo + 1]); var az := JNum(a[oo + 2]);
          var ck := IntToStr(Floor((ax * e[0] + ay * e[1] + az * e[2]) / 40)) + ',' + IntToStr(Floor((ax * nn[0] + ay * nn[1] + az * nn[2]) / 40));
          var l := g.get(ck);
          if not Truthy(l) then
          begin
            l := NewArr;
            g.set(ck, l);
          end;
          l.push(i);
        end;
        t.treeGrid := O(['g', g, 'e', e, 'n', nn]);
      end;
      var GG := t.treeGrid;
      var ge := vec(GG.e); var gn := vec(GG.n);
      var pe := lp[0] * ge[0] + lp[1] * ge[1] + lp[2] * ge[2]; var pn := lp[0] * gn[0] + lp[1] * gn[1] + lp[2] * gn[2];
      var cand: TIntArray := [];
      for var cy := Floor((pn - r) / 40) to Floor((pn + r) / 40) do
        for var cx := Floor((pe - r) / 40) to Floor((pe + r) / 40) do
        begin
          var l := GG.g.get(IntToStr(cx) + ',' + IntToStr(cy));
          if Truthy(l) then for var k := 0 to ArrLen(l) - 1 do cand.Add(Round(JNum(l[k])));
        end;
      var slot := 0;
      if not IsUndef(t.slot) and not IsNullish(t.slot) then slot := Round(JNum(t.slot));
      for var i in cand do
      begin
        var oo := i * 4;
        if hasIn(t.felled, i) then continue;
        var d0 := JNum(a[oo]) - lp[0]; var d1 := JNum(a[oo + 1]) - lp[1]; var d2 := JNum(a[oo + 2]) - lp[2];
        var h := d0 * up[0] + d1 * up[1] + d2 * up[2];
        var hx := d0 - up[0] * h; var hy := d1 - up[1] * h; var hz := d2 - up[2] * h;
        if hx * hx + hy * hy + hz * hz > r * r then continue;
        var bits := JNum(u32[oo + 3]);
        var kt := unpackTree(bits);
        var dim := dims[kt.variant];
        if not Truthy(dim) then dim := O(['height', 10, 'crownR', 3]);
        var height := JNum(dim.height) * JNum(kt.scale);
        var tid: Integer;
        asm @tid = ((@slot) << 15) | (@i); end;
        &out.push(O(['key', IntToStr(x) + '/' + IntToStr(y) + ':' + IntToStr(i), 'tile', t, 'idx', i, 'k', bits, 'variant', kt.variant, 'id', tid,
          'pos', V3(tc[0] + JNum(a[oo]), tc[1] + JNum(a[oo + 1]), tc[2] + JNum(a[oo + 2])),
          'height', height, 'crownR', JNum(dim.crownR) * JNum(kt.scale), 'crownBase', height * 0.3, 'trunkR', Max(0.12, 0.022 * height)]));
      end;
    end;
  result := &out;
end;

procedure TDetailLayer.fellTree(ref: Variant);
begin
  var t := ref.tile;
  if not Truthy(t) or IsUndef(t.slot) or not Truthy(t.treeData) then exit;
  if not Truthy(t.felled) then t.felled := NewSet;
  t.felled.add(ref.idx);
  // moved far under the ground: no longer drawn
  r.device.queue.writeBuffer(pool, (JNum(t.slot) * SLOT + JNum(ref.idx)) * 16, F32(Variant([0.0, 0.0, -1e5])));
end;

procedure TDetailLayer.destroyLayer;
begin
  for var i := 0 to ArrLen(workers) - 1 do workers[i].terminate();
  rebuild;
  var bs := Arr([tVerts, tIdx, pool, slotBuf, counters, vis, args, cullU, treeU, cVerts, cIdx, cInst]);
  for var i := 0 to ArrLen(bs) - 1 do bs[i].destroy();
end;

end.
