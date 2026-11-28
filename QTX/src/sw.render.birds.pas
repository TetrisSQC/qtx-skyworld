unit sw.render.birds;

// 1:1 port of NativeJS/src/render/birds.js
// The birds (sw.birds) drawn: per species a body, four wing segments and a
// one-piece far model (public/birds.bin.gz, read like the Hornet's model),
// instanced, each instance a camera-relative origin and three scaled axes.
// Plain diffuse feathers lit by the sun (with its shadows) and the sky, as
// Rust's inst.wgsl draws trim. The shader is sw.render.birds_wgsl (generated).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.webgpu, sw.airframe, sw.render.renderer, sw.render.birds_wgsl, sw.aircraft.fa18_model, sw.birds;

const
  BIRDS_URL = 'birds.bin.gz';

type
  TBirdLayer = class(TRenderLayer)
  public
    r: TRenderer;
    birds: TBirds;
    enabled, ready: Boolean;
    // [{mesh, first, n}]
    runs: Variant;
    cap: Integer;
    buf, data, vbuf, ibuf, vertex, pipe, shadowPipe: Variant;
    // {birds, drawn}
    stats: Variant;
    // [{first, count, base}] per mesh id; per kind the hinges, the far model's half span
    meshes, pivots, reach, lists: Variant;
    constructor Create(renderer: TRenderer; abirds: TBirds);
    // the models (a promise)
    function load: Variant;
    procedure prepare(f: Variant); override;
    procedure draw(pass, apipe: Variant);
    procedure drawOpaque(pass, f: Variant); override;
    // (only the nearest cascade: a bird's shadow is a speck)
    procedure drawShadow(pass: Variant; c: Integer; f: Variant); override;
  end;

implementation

const
  IV = 16; // floats per instance: origin + pad, x, y, z (+ pad)

function asFaObj(v: Variant): TFaObj;
begin
  asm @result = @v; end;
end;

constructor TBirdLayer.Create(renderer: TRenderer; abirds: TBirds);
begin
  r := renderer;
  birds := abirds;
  &label := 'Vögel';
  hasPrepare := true;
  hasDrawOpaque := true;
  hasDrawShadow := true;
  enabled := true;
  ready := false;
  runs := NewArr;
  cap := 0;
  buf := JNull;
  stats := O(['birds', 0, 'drawn', 0]);
  var d := renderer.device;
  var &mod := d.createShaderModule(ShaderDesc(BIRDS_WGSL, 'birds'));
  var inst := NewArr;
  for var k := 0 to 3 do inst.push(O(['shaderLocation', 3 + k, 'offset', 16 * k, 'format', 'float32x4']));
  vertex := O([
    'module', &mod,
    'entryPoint', 'vs',
    'buffers', Arr([
      O(['arrayStride', 40, 'attributes', Arr([O(['shaderLocation', 0, 'offset', 0, 'format', 'float32x3']), O(['shaderLocation', 1, 'offset', 12, 'format', 'float32x3']),
        O(['shaderLocation', 2, 'offset', 24, 'format', 'float32x4'])])]),
      O(['arrayStride', IV * 4, 'stepMode', 'instance', 'attributes', inst])])]);
  var layout := d.createPipelineLayout(O(['bindGroupLayouts', Arr([renderer.globalsLayout])]));
  pipe := d.createRenderPipeline(O([
    'label', 'birds',
    'layout', layout,
    'vertex', vertex,
    'fragment', O(['module', &mod, 'entryPoint', 'fs', 'targets', MAIN_TARGETS]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH, 'depthWriteEnabled', true, 'depthCompare', 'greater']),
    'multisample', O(['count', MSAA])]));
  shadowPipe := renderer.shadowPipeline('birds', layout, vertex);
  load.catch(procedure (e: Variant) begin ConsoleWarn('birds: ' + JStr(e.message)); end);
end;

function TBirdLayer.load: Variant;
begin
  var me := Self;
  result := JFetch(BIRDS_URL).then(function (res: Variant): Variant
    begin
      if not Truthy(res.ok) then JSThrow('model ' + JStr(res.status));
      result := res.arrayBuffer();
    end).then(lambda (ab: Variant): Variant => gunzip(U8(ab))).then(function (bytes: Variant): Variant
    begin
      var objs := parseModel(bytes, 'birds');
      var verts := NewArr; var idx := NewArr;
      me.meshes := NewArr;
      me.pivots := NewArr;
      me.reach := NewArr;
      var sp := SPECIES; var pcs := PIECES;
      for var k in KINDS do
      begin
        var piv := NewArr;
        for var pi_ := 0 to pcs.Length - 1 do
        begin
          var name := sp[k].name + ' ' + pcs[pi_];
          var ov := objs.get(name);
          if not Truthy(ov) then JSThrow('no piece "' + name + '"');
          var fo := asFaObj(ov);
          if (pi_ >= 1) and (pi_ <= 4) then piv.push(fo.pivot);
          var m := fo.mesh;
          var nv := m.pos.Length div 3;
          var base := ArrLen(verts) div 10;
          var rch: Float := 0;
          for var i := 0 to nv - 1 do
          begin
            verts.push(m.pos[i * 3], m.pos[i * 3 + 1], m.pos[i * 3 + 2], m.nrm[i * 3], m.nrm[i * 3 + 1], m.nrm[i * 3 + 2], m.col[i * 4], m.col[i * 4 + 1], m.col[i * 4 + 2], 1);
            rch := Max(rch, Abs(m.pos[i * 3]));
          end;
          if pcs[pi_] = 'far' then me.reach[k] := rch;
          me.meshes.push(O(['first', ArrLen(idx), 'count', m.idx.Length, 'base', base]));
          for var ii in m.idx do idx.push(ii);
        end;
        me.pivots[k] := piv;
      end;
      var d := me.r.device;
      var vb := F32(verts); var ib := U32(idx);
      me.vbuf := d.createBuffer(BufferDesc(Integer(vb.byteLength), BU_VERTEX or BU_COPY_DST, 'bird meshes'));
      d.queue.writeBuffer(me.vbuf, 0, vb);
      me.ibuf := d.createBuffer(BufferDesc(Integer(ib.byteLength), BU_INDEX or BU_COPY_DST, 'bird indices'));
      d.queue.writeBuffer(me.ibuf, 0, ib);
      me.lists := NewArr;
      for var i := 0 to ArrLen(me.meshes) - 1 do me.lists.push(NewArr);
      me.ready := true;
      result := JNull;
    end);
end;

procedure TBirdLayer.prepare(f: Variant);
begin
  runs := NewArr;
  if (not enabled) or (not ready) or (ArrLen(birds.flocks) = 0) then exit;
  var fov: Float := JNum(Coalesce(f.fovY, 1));
  var px := (2 * Tan(fov / 2)) / Max(r.size[1], 1);
  var dir: TVec;
  if Truthy(f.dir) then dir := TVec(f.dir) else dir := [0.0, 0.0, 0.0];
  var L := lists;
  for var i := 0 to ArrLen(L) - 1 do L[i].length := 0;
  var cnt := 0;
  birds.instances(TVec(f.cam), px,
    // (in front of the camera, with a margin: the near birds' wings reach out)
    lambda (const rel: TVec; rad: Float): Boolean => rel[0] * dir[0] + rel[1] * dir[1] + rel[2] * dir[2] > -rad - 2,
    reach, pivots,
    procedure (mesh: Integer; const o, x, y, z: TVec)
    begin
      L[mesh].push(o[0], o[1], o[2], 0, x[0], x[1], x[2], 0, y[0], y[1], y[2], 0, z[0], z[1], z[2], 0);
      cnt := cnt + 1;
    end);
  stats := O(['birds', birds.count, 'drawn', cnt]);
  if cnt = 0 then exit;
  if cnt > cap then
  begin
    if Truthy(buf) then buf.destroy();
    cap := Max(1024, Round(Pow(2, Ceil(Log2F(cnt)))));
    buf := r.device.createBuffer(BufferDesc(cap * IV * 4, BU_VERTEX or BU_COPY_DST, 'bird instances'));
    data := F32(cap * IV);
  end;
  var k := 0;
  for var m := 0 to ArrLen(L) - 1 do
  begin
    if ArrLen(L[m]) = 0 then continue;
    data.set(L[m], k * IV);
    runs.push(O(['mesh', m, 'first', k, 'n', ArrLen(L[m]) div IV]));
    k := k + ArrLen(L[m]) div IV;
  end;
  r.device.queue.writeBuffer(buf, 0, data, 0, k * IV);
end;

procedure TBirdLayer.draw(pass, apipe: Variant);
begin
  pass.setPipeline(apipe);
  pass.setVertexBuffer(0, vbuf);
  pass.setVertexBuffer(1, buf);
  pass.setIndexBuffer(ibuf, 'uint32');
  for var i := 0 to ArrLen(runs) - 1 do
  begin
    var run := runs[i];
    var m := meshes[run.mesh];
    pass.drawIndexed(m.count, run.n, m.first, m.base, run.first);
  end;
end;

procedure TBirdLayer.drawOpaque(pass, f: Variant);
begin
  if ArrLen(runs) > 0 then draw(pass, pipe);
end;

procedure TBirdLayer.drawShadow(pass: Variant; c: Integer; f: Variant);
begin
  if (ArrLen(runs) > 0) and (c = 0) then draw(pass, shadowPipe);
end;

end.
