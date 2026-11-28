unit sw.render.rubble;

// 1:1 port of NativeJS/src/render/rubble.js
// A building's blocks as it comes down (sw.destruct TRubble): one box per
// block, instanced, each instance a camera-relative origin and three axes
// scaled to its half size, and its colour. Pieces of outer wall show a row of
// windows on their broad faces; the rest is plain concrete, floor or roof.
// Lit like the birds (sun with its shadows, sky), with aerial perspective.
// The shader is sw.render.rubble_wgsl (generated).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.webgpu, sw.render.renderer, sw.render.rubble_wgsl, sw.destruct;

type
  TRubbleLayer = class(TRenderLayer)
  public
    r: TRenderer;
    rubble: TRubble;
    enabled: Boolean;
    n, cap: Integer;
    buf, data, vbuf, ibuf, vertex, pipe, shadowPipe: Variant;
    constructor Create(renderer: TRenderer; arubble: TRubble);
    procedure prepare(f: Variant); override;
    procedure draw(pass, apipe: Variant);
    procedure drawOpaque(pass, f: Variant); override;
    procedure drawShadow(pass: Variant; c: Integer; f: Variant); override;
  end;

implementation

const
  IV = 16; // floats per instance: origin + mat, x + r, y + g, z + b

// a unit cube (-1..1), flat faces: 24 corners (pos, normal), 36 indices: {v: Float32Array, idx: Uint16Array}
function cube: Variant;
begin
  var v := NewArr; var idx := NewArr;
  var fl: TVecArray := [
    v3(1, 0, 0), v3(0, 1, 0), v3(0, 0, 1),
    v3(-1, 0, 0), v3(0, 0, 1), v3(0, 1, 0),
    v3(0, 1, 0), v3(0, 0, 1), v3(1, 0, 0),
    v3(0, -1, 0), v3(1, 0, 0), v3(0, 0, 1),
    v3(0, 0, 1), v3(1, 0, 0), v3(0, 1, 0),
    v3(0, 0, -1), v3(0, 1, 0), v3(1, 0, 0)];
  var st: TFloatArray := [-1, -1, 1, -1, 1, 1, -1, 1];
  for var fi := 0 to 5 do
  begin
    var nrm := fl[3 * fi]; var a := fl[3 * fi + 1]; var b := fl[3 * fi + 2];
    var base := ArrLen(v) div 6;
    for var k := 0 to 3 do
    begin
      var s := st[2 * k]; var t := st[2 * k + 1];
      v.push(nrm[0] + a[0] * s + b[0] * t, nrm[1] + a[1] * s + b[1] * t, nrm[2] + a[2] * s + b[2] * t, nrm[0], nrm[1], nrm[2]);
    end;
    idx.push(base, base + 1, base + 2, base, base + 2, base + 3);
  end;
  result := O(['v', F32(v), 'idx', U16(idx)]);
end;

constructor TRubbleLayer.Create(renderer: TRenderer; arubble: TRubble);
begin
  r := renderer;
  rubble := arubble;
  &label := 'Trümmer';
  hasPrepare := true;
  hasDrawOpaque := true;
  hasDrawShadow := true;
  enabled := true;
  n := 0;
  cap := 0;
  buf := JNull;
  var d := renderer.device;
  var c := cube;
  vbuf := d.createBuffer(BufferDesc(Integer(c.v.byteLength), BU_VERTEX or BU_COPY_DST, 'rubble cube'));
  d.queue.writeBuffer(vbuf, 0, c.v);
  ibuf := d.createBuffer(BufferDesc(128, BU_INDEX or BU_COPY_DST, 'rubble cube indices'));
  d.queue.writeBuffer(ibuf, 0, c.idx);
  var &mod := d.createShaderModule(ShaderDesc(RUBBLE_WGSL, 'rubble'));
  var inst := NewArr;
  for var k := 0 to 3 do inst.push(O(['shaderLocation', 2 + k, 'offset', 16 * k, 'format', 'float32x4']));
  vertex := O([
    'module', &mod,
    'entryPoint', 'vs',
    'buffers', Arr([
      O(['arrayStride', 24, 'attributes', Arr([O(['shaderLocation', 0, 'offset', 0, 'format', 'float32x3']), O(['shaderLocation', 1, 'offset', 12, 'format', 'float32x3'])])]),
      O(['arrayStride', IV * 4, 'stepMode', 'instance', 'attributes', inst])])]);
  var layout := d.createPipelineLayout(O(['bindGroupLayouts', Arr([renderer.globalsLayout])]));
  pipe := d.createRenderPipeline(O([
    'label', 'rubble',
    'layout', layout,
    'vertex', vertex,
    'fragment', O(['module', &mod, 'entryPoint', 'fs', 'targets', MAIN_TARGETS]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH, 'depthWriteEnabled', true, 'depthCompare', 'greater']),
    'multisample', O(['count', MSAA])]));
  shadowPipe := renderer.shadowPipeline('rubble', layout, vertex);
end;

procedure TRubbleLayer.prepare(f: Variant);
begin
  n := 0;
  var L := rubble.chunks;
  if (not enabled) or (ArrLen(L) = 0) then exit;
  if ArrLen(L) > cap then
  begin
    if Truthy(buf) then buf.destroy();
    cap := Max(1024, Round(Pow(2, Ceil(Log2F(ArrLen(L))))));
    buf := r.device.createBuffer(BufferDesc(cap * IV * 4, BU_VERTEX or BU_COPY_DST, 'rubble blocks'));
    data := F32(cap * IV);
  end;
  var cam := TVec(f.cam); var D := data;
  var k := 0;
  for var i := 0 to ArrLen(L) - 1 do
  begin
    var c := L[i];
    var ox := JNum(c.pos[0]) - cam[0]; var oy := JNum(c.pos[1]) - cam[1]; var oz := JNum(c.pos[2]) - cam[2];
    if ox * ox + oy * oy + oz * oz > RT(7000) * 7000 then continue;
    var rot := TVec(c.rot);
    var x := qRotate(rot, [JNum(c.half[0]), 0, 0]); var y := qRotate(rot, [0, JNum(c.half[1]), 0]); var z := qRotate(rot, [0, 0, JNum(c.half[2])]);
    var o := k * IV;
    D[o] := ox; D[o + 1] := oy; D[o + 2] := oz; D[o + 3] := c.mat;
    D[o + 4] := x[0]; D[o + 5] := x[1]; D[o + 6] := x[2]; D[o + 7] := c.col[0];
    D[o + 8] := y[0]; D[o + 9] := y[1]; D[o + 10] := y[2]; D[o + 11] := c.col[1];
    D[o + 12] := z[0]; D[o + 13] := z[1]; D[o + 14] := z[2]; D[o + 15] := c.col[2];
    k := k + 1;
  end;
  n := k;
  if k > 0 then r.device.queue.writeBuffer(buf, 0, D, 0, k * IV);
end;

procedure TRubbleLayer.draw(pass, apipe: Variant);
begin
  pass.setPipeline(apipe);
  pass.setVertexBuffer(0, vbuf);
  pass.setVertexBuffer(1, buf);
  pass.setIndexBuffer(ibuf, 'uint16');
  pass.drawIndexed(36, n);
end;

procedure TRubbleLayer.drawOpaque(pass, f: Variant);
begin
  if n > 0 then draw(pass, pipe);
end;

procedure TRubbleLayer.drawShadow(pass: Variant; c: Integer; f: Variant);
begin
  if (n > 0) and (c < 2) then draw(pass, shadowPipe);
end;

end.
