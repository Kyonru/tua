-- Optional camera lens: a pixel view, tilt-shift, depth of field and
-- outlines.
--
-- The blur follows the scatter-as-gather design in Jasper Flick's
-- "Depth of Field" tutorial (Catlike Coding): a signed circle of
-- confusion, a disc of samples split into background and foreground, and
-- a final blend with the sharp image. Samples use a Vogel spiral.
local Lens = {}

-- Blur runs on a copy small enough that the largest radius is about this
-- many pixels, so 48 samples still cover the disc evenly.
local BLUR_PIXELS = 8
local MAX_BLUR = 0.05

local function finite(n)
  return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local function number(value, default, low, high, message)
  if value == nil then
    return default
  end
  assert(finite(value) and value >= low and value <= high, message)
  return value
end

function Lens.height(height)
  if height == nil then
    return nil
  end
  assert(
    finite(height) and height == math.floor(height) and height >= 8 and height <= 4096,
    "camera resolution must be a whole number of pixels from 8 to 4096"
  )
  return height
end

function Lens.tiltShift(spec)
  assert(type(spec) == "table", "setTiltShift expects a settings table or nil")
  local angle = number(spec.angle, 0, -math.huge, math.huge, "tilt-shift angle must be finite")
  return {
    center = number(spec.center, 0.5, 0, 1, "tilt-shift center must be in [0,1]"),
    width = number(spec.width, 0.2, 0, 1, "tilt-shift width must be in [0,1]"),
    falloff = number(spec.falloff, 0.3, 1e-6, math.huge, "tilt-shift falloff must be positive"),
    blur = number(spec.blur, 0.01, 0, MAX_BLUR, "tilt-shift blur must be in [0,0.05]"),
    axisX = -math.sin(angle),
    axisY = math.cos(angle),
  }
end

function Lens.depthOfField(spec)
  assert(type(spec) == "table", "setDepthOfField expects a settings table or nil")
  local focus = spec.focus
  assert(finite(focus) and focus >= 0, "depth of field needs a finite focus distance")
  local near = spec.near
  assert(near == nil or type(near) == "boolean", "depth of field near must be a boolean")
  return {
    focus = focus,
    range = number(spec.range, 0, 0, math.huge, "depth of field range must be nonnegative"),
    falloff = number(
      spec.falloff,
      math.max(focus, 1),
      1e-6,
      math.huge,
      "depth of field falloff must be positive"
    ),
    blur = number(spec.blur, 0.01, 0, MAX_BLUR, "depth of field blur must be in [0,0.05]"),
    near = near ~= false,
  }
end

-- Lines darken the near side of each silhouette, so they never spread onto
-- the sky or the surface behind.
function Lens.outline(spec)
  assert(type(spec) == "table", "setOutline expects a settings table or nil")
  local color = spec.color
  if color == nil then
    color = { 0, 0, 0, 0.5 }
  end
  assert(type(color) == "table", "outline color must be RGBA")
  for i = 1, 4 do
    assert(finite(color[i]) and color[i] >= 0 and color[i] <= 1, "outline RGBA must be in [0,1]")
  end
  local first = number(spec.startDepth, 0, 0, math.huge, "outline startDepth must be nonnegative")
  local last = spec.endDepth
  assert(
    last == nil or finite(last) and last > first,
    "outline endDepth must be finite and beyond startDepth"
  )
  local fade = number(spec.fade, 0, 0, math.huge, "outline fade must be nonnegative")
  return {
    color = { color[1], color[2], color[3], color[4] },
    -- The threshold, where lines start and end, and one over the fade. No
    -- end is a distance no view reaches, and no fade reaches full strength
    -- a ten-thousandth of a unit inside the range.
    band = {
      number(spec.threshold, 0.1, 1e-6, math.huge, "outline threshold must be positive"),
      first,
      last or 1e9,
      fade > 0 and 1 / fade or 1e4,
    },
  }
end

-- OpenGL ES pixel shaders default to medium precision, which mobile GPUs
-- run as 16-bit floats. That cannot hold one minus a far depth or a texel
-- position on a wide canvas, so depth and texture positions ask for high
-- precision where the GPU has it. LÖVE's GLSL 1 Texel is a function with
-- default-precision parameters, so lensTexel calls the built-in sampler,
-- after removing LÖVE's alias that reserves the name texture. Both are
-- defined for every pass.
local cocSource = [[
uniform vec4 tiltBand;
uniform vec2 tiltAxis;
uniform float aspect;
uniform LENS_HIGHP vec4 focusBand;
uniform LENS_HIGHP vec2 depthScale;
uniform float nearBlur;
uniform float cocScale;
uniform LENS_HIGHP Image depthMap;

// Signed blur radius as a share of the largest radius. Negative values lie
// in front of the focus band and may spread over sharper pixels.
float lensCoc(LENS_HIGHP vec2 uv) {
  float coc = 0.0;
#ifdef LENS_TILT
  vec2 p = vec2((uv.x - 0.5) * aspect, uv.y - tiltBand.x);
  float distance = abs(dot(p, tiltAxis));
  coc = tiltBand.w * clamp((distance - tiltBand.y) * tiltBand.z, 0.0, 1.0);
#endif
#ifdef LENS_DEPTH
  LENS_HIGHP float d = lensTexel(depthMap, uv).r;
  // Clear depth is sky, even when the orthographic far plane is close.
  if (d >= 1.0) return max(coc, focusBand.w) * cocScale;
  LENS_HIGHP float z = depthScale.y > 0.5 ? depthScale.x / max(1.0 - d, 1e-7) : depthScale.x * d;
  LENS_HIGHP float delta = z - focusBand.x;
  float amount = focusBand.w * clamp((abs(delta) - focusBand.y) * focusBand.z, 0.0, 1.0);
  if (delta < 0.0) amount *= -nearBlur;
  if (abs(amount) > coc) coc = amount;
#endif
  return coc * cocScale;
}
]]

-- Lines are part of the scene, so the prepare pass draws them into the copy
-- it blurs, and the composite into the sharp image.
local outlineSource = [[
uniform vec4 outlineColor;
// The threshold, the depths where lines start and end, and one over the
// depth over which they fade in and out.
uniform LENS_HIGHP vec4 outlineBand;
// The scene's size in pixels.
uniform LENS_HIGHP vec2 outlineSize;

// How far a neighbor lies behind the surface this pixel continues, as a
// share of the neighbor's distance. Depth buffer values change evenly across
// the screen over any flat surface, however steeply it is seen, so their
// second difference is zero there and grows only past an edge.
float lensJump(LENS_HIGHP float center, LENS_HIGHP float a, LENS_HIGHP float b) {
  LENS_HIGHP float bend = a + b - 2.0 * center;
  if (bend <= 0.0) return 0.0;
  if (depthScale.y > 0.5) return bend / max(1.0 - center, 1e-7);
  return bend / (center + bend);
}

vec4 lensOutline(vec4 color, LENS_HIGHP vec2 uv) {
  LENS_HIGHP vec2 texel = 1.0 / outlineSize;
  LENS_HIGHP vec2 cell = (floor(uv * outlineSize) + 0.5) * texel;
  LENS_HIGHP float d = lensTexel(depthMap, cell).r;
  // Clear depth is sky, which takes no line.
  if (d >= 1.0) return color;
  LENS_HIGHP float left = lensTexel(depthMap, cell - vec2(texel.x, 0.0)).r;
  LENS_HIGHP float right = lensTexel(depthMap, cell + vec2(texel.x, 0.0)).r;
  LENS_HIGHP float up = lensTexel(depthMap, cell - vec2(0.0, texel.y)).r;
  LENS_HIGHP float down = lensTexel(depthMap, cell + vec2(0.0, texel.y)).r;
  // Past the edges of the view, the surface continues as it was going.
  if (cell.x < texel.x) left = 2.0 * d - right;
  if (cell.x > 1.0 - texel.x) right = 2.0 * d - left;
  if (cell.y < texel.y) up = 2.0 * d - down;
  if (cell.y > 1.0 - texel.y) down = 2.0 * d - up;
  float jump = max(lensJump(d, left, right), lensJump(d, up, down));
  if (jump < outlineBand.x) return color;
  LENS_HIGHP float z = depthScale.y > 0.5 ? depthScale.x / max(1.0 - d, 1e-7) : depthScale.x * d;
  float amount = outlineColor.a * clamp((z - outlineBand.y) * outlineBand.w, 0.0, 1.0)
    * clamp((outlineBand.z - z) * outlineBand.w, 0.0, 1.0);
  return vec4(mix(color.rgb, outlineColor.rgb * color.a, amount), color.a);
}
]]

local prepareSource = [[
// A custom void effect() must declare the drawn texture itself.
uniform Image MainTex;
// Half a blur pixel in scene texture units. Each bilinear tap averages
// four scene pixels, so four taps cover a 4x4 block.
uniform LENS_HIGHP vec2 sampleOffset;

vec4 lensSample(LENS_HIGHP vec2 uv) {
#ifdef LENS_OUTLINE
  return lensOutline(lensTexel(MainTex, uv), uv);
#else
  return lensTexel(MainTex, uv);
#endif
}

void effect() {
  LENS_HIGHP vec2 uv = VaryingTexCoord.xy;
#ifdef LENS_DOWNSAMPLE
  LENS_HIGHP vec2 o = sampleOffset;
  LENS_HIGHP vec2 a = uv + vec2(-o.x, -o.y);
  LENS_HIGHP vec2 b = uv + vec2(o.x, -o.y);
  LENS_HIGHP vec2 c = uv + vec2(-o.x, o.y);
  LENS_HIGHP vec2 d = uv + vec2(o.x, o.y);
  vec4 color = 0.25 * (lensSample(a) + lensSample(b) + lensSample(c) + lensSample(d));
  float ka = lensCoc(a);
  float kb = lensCoc(b);
  float kc = lensCoc(c);
  float kd = lensCoc(d);
  float high = max(max(ka, kb), max(kc, kd));
  float low = min(min(ka, kb), min(kc, kd));
  float coc = high >= -low ? high : low;
#else
  vec4 color = lensSample(uv);
  float coc = lensCoc(uv);
#endif
  love_Canvases[0] = color;
  love_Canvases[1] = vec4(coc * 0.5 + 0.5, 0.0, 0.0, 1.0);
}
]]

-- The disc offsets come from a uniform array filled once per shader, so
-- the loop does no trigonometry. Small GPUs spend most of the pass there.
local bokehSource = [[
uniform vec3 kernel[SAMPLES];
uniform Image MainTex;
uniform Image cocMap;
// The largest radius in texture units, and in blur pixels.
uniform LENS_HIGHP vec2 reach;
uniform float radius;

float weigh(float coc, float r) {
  return clamp((coc - r + 2.0) / 2.0, 0.0, 1.0);
}

// Only pixels in front of the focus spread over their neighbors. Without
// the gate, sharp pixels next to the center would count as foreground
// whenever the blur radius is small.
float spread(float coc, float r) {
  return weigh(-coc, r) * clamp(-coc, 0.0, 1.0);
}

void effect() {
  LENS_HIGHP vec2 uv = VaryingTexCoord.xy;
  float center = (lensTexel(cocMap, uv).r * 2.0 - 1.0) * radius;
  vec4 centerColor = lensTexel(MainTex, uv);
  float backgroundWeight = weigh(max(0.0, center), 0.0);
  float foregroundWeight = spread(center, 0.0);
  vec4 background = centerColor * backgroundWeight;
  vec4 foreground = centerColor * foregroundWeight;
  for (int i = 0; i < SAMPLES; i++) {
    vec3 k = kernel[i];
    float r = k.z * radius;
    LENS_HIGHP vec2 at = uv + k.xy * reach;
    vec4 color = lensTexel(MainTex, at);
    float coc = (lensTexel(cocMap, at).r * 2.0 - 1.0) * radius;
    float bw = weigh(max(0.0, min(center, coc)), r);
    float fw = spread(coc, r);
    background += color * bw;
    foreground += color * fw;
    backgroundWeight += bw;
    foregroundWeight += fw;
  }
  background /= max(backgroundWeight, 1e-4);
  foreground /= max(foregroundWeight, 1e-4);
  float coverage = min(1.0, foregroundWeight * 3.14159265 / float(SAMPLES + 1));
  love_Canvases[0] = mix(background, foreground, coverage);
  love_Canvases[1] = vec4(coverage, 0.0, 0.0, 1.0);
}
]]

local compositeSource = [[
uniform LENS_HIGHP vec2 sceneSize;
uniform float snap;
#ifdef LENS_BLUR
uniform Image blurMap;
uniform Image coverageMap;
uniform LENS_HIGHP vec2 blurTexel;
uniform float scenePixels;
#endif
vec4 effect(vec4 tint, Image scene, vec2 position, vec2 screen) {
  LENS_HIGHP vec2 uv = VaryingTexCoord.xy;
  if (snap > 0.5) uv = (floor(uv * sceneSize) + 0.5) / sceneSize;
  vec4 sharp = lensTexel(scene, uv);
#ifdef LENS_OUTLINE
  sharp = lensOutline(sharp, uv);
#endif
#ifndef LENS_BLUR
  return sharp * tint;
#else
  float strength = smoothstep(0.1, 1.0, abs(lensCoc(uv)) * scenePixels);
  LENS_HIGHP vec2 o = blurTexel * 0.5;
  vec4 blurred = 0.25 * (lensTexel(blurMap, uv + vec2(-o.x, -o.y)) + lensTexel(blurMap, uv + vec2(o.x, -o.y))
    + lensTexel(blurMap, uv + vec2(-o.x, o.y)) + lensTexel(blurMap, uv + vec2(o.x, o.y)));
  float coverage = 0.25 * (lensTexel(coverageMap, uv + vec2(-o.x, -o.y)).r
    + lensTexel(coverageMap, uv + vec2(o.x, -o.y)).r
    + lensTexel(coverageMap, uv + vec2(-o.x, o.y)).r
    + lensTexel(coverageMap, uv + vec2(o.x, o.y)).r);
  float t = strength + coverage - strength * coverage;
  return mix(sharp, blurred, t) * tint;
#endif
}
]]

local shaders = {}

-- Points of a Vogel spiral filling the unit disc: offset and distance.
local function vogel(count)
  local points = {}
  for i = 0, count - 1 do
    local distance = math.sqrt((i + 0.5) / count)
    local angle = i * 2.39996323
    points[i + 1] = { math.cos(angle) * distance, math.sin(angle) * distance, distance }
  end
  return points
end

-- A pass's shader for the effects in a draw's plan.
local function shader(kind, plan, samples)
  local tilt = plan ~= nil and plan.tilt ~= nil
  local depth = plan ~= nil and plan.dof ~= nil
  local downsample = kind == "prepare" and plan.divisor > 1
  local outline = kind ~= "bokeh" and plan.outline ~= nil
  local blur = kind == "composite" and plan.blur
  local key = kind
    .. (tilt and "t" or "")
    .. (depth and "d" or "")
    .. (downsample and "s" or "")
    .. (outline and "o" or "")
    .. (blur and "b" or "")
    .. (samples or "")
  local compiled = shaders[key]
  if compiled then
    return compiled
  end
  local defines = "#define LENS_HIGHP LOVE_HIGHP_OR_MEDIUMP\n"
    .. "#if __VERSION__ >= 130\n#undef texture\n#define lensTexel texture\n#else\n#define lensTexel texture2D\n#endif\n"
  if tilt then
    defines = defines .. "#define LENS_TILT\n"
  end
  if depth then
    defines = defines .. "#define LENS_DEPTH\n"
  end
  if downsample then
    defines = defines .. "#define LENS_DOWNSAMPLE\n"
  end
  if outline then
    defines = defines .. "#define LENS_OUTLINE\n"
  end
  if blur then
    defines = defines .. "#define LENS_BLUR\n"
  end
  if samples then
    defines = defines .. "#define SAMPLES " .. samples .. "\n"
  end
  local body
  if kind == "bokeh" then
    body = bokehSource
  else
    body = cocSource
      .. (outline and outlineSource or "")
      .. (kind == "prepare" and prepareSource or compositeSource)
  end
  compiled = love.graphics.newShader(defines .. body)
  if samples then
    compiled:send("kernel", unpack(vogel(samples)))
  end
  shaders[key] = compiled
  return compiled
end

local depthFormat

local function readableDepthFormat()
  if depthFormat == nil then
    local formats = love.graphics.getCanvasFormats(true)
    depthFormat = false
    for _, format in ipairs({ "depth24", "depth32f", "depth16" }) do
      if formats[format] then
        depthFormat = format
        break
      end
    end
  end
  return depthFormat or nil
end

local blurSupported

local function canBlur()
  if blurSupported == nil then
    blurSupported = (love.graphics.getSystemLimits().multicanvas or 1) >= 2
  end
  return blurSupported
end

-- Each camera keeps its canvases and replaces one only when its size or
-- sample count changes.
local function canvas(camera, name, width, height, settings)
  local canvases = camera.lensCanvases
  if not canvases then
    canvases = {}
    camera.lensCanvases = canvases
  end
  local current = canvases[name]
  local msaa = settings.msaa or 0
  if
    current
    and current:getWidth() == width
    and current:getHeight() == height
    and current:getMSAA() == msaa
  then
    return current
  end
  local replacement = love.graphics.newCanvas(width, height, settings)
  canvases[name] = replacement
  if current then
    current:release()
  end
  return replacement
end

function Lens.release(camera)
  local canvases = camera.lensCanvases
  if canvases then
    for _, current in pairs(canvases) do
      current:release()
    end
    camera.lensCanvases = nil
  end
end

local function sendCoc(target, camera, tilt, dof, largest, width, height, scale)
  if tilt then
    local half = tilt.width / 2
    target:send("tiltBand", { tilt.center, half, 1 / tilt.falloff, tilt.blur })
    target:send("tiltAxis", { tilt.axisX, tilt.axisY })
    target:send("aspect", width / height)
  end
  if dof then
    target:send("focusBand", { dof.focus, dof.range / 2, 1 / dof.falloff, dof.blur })
    target:send("depthScale", { scale, camera.perspective and 1 or 0 })
    target:send("nearBlur", dof.near and 1 or 0)
    target:send("depthMap", camera.lensCanvases.depth)
  end
  target:send("cocScale", 1 / largest)
end

local function sendOutline(target, camera, outline, width, height, scale)
  target:send("depthMap", camera.lensCanvases.depth)
  target:send("depthScale", { scale, camera.perspective and 1 or 0 })
  target:send("outlineColor", outline.color)
  target:send("outlineBand", outline.band)
  target:send("outlineSize", { width, height })
end

local function pass(source, destination, coc, effect, scaleX, scaleY)
  local g = love.graphics
  g.setCanvas(destination, coc)
  g.setShader(effect)
  g.draw(source, 0, 0, 0, scaleX, scaleY)
end

-- Render the scene into the camera's canvas, blur it if needed, then leave
-- the composite parameters ready. Runs inside a graphics push.
local function render(world, camera, renderSolid, items, paint, background, foliage, ramp, plan)
  local g = love.graphics
  local scene = canvas(camera, "scene", plan.width, plan.height, { dpiscale = 1, msaa = plan.msaa })
  local depth
  if plan.dof or plan.outline then
    depth = canvas(camera, "depth", plan.width, plan.height, {
      format = plan.depthFormat,
      readable = true,
      dpiscale = 1,
    })
    depth:setFilter("nearest", "nearest")
  end
  plan.scale = renderSolid(
    world,
    camera,
    scene,
    items,
    paint,
    false,
    background,
    depth,
    foliage,
    ramp,
    plan.waters
  )
  if not plan.blur then
    return
  end
  local width, height, divisor = plan.width, plan.height, plan.divisor
  local blurWidth, blurHeight = math.ceil(width / divisor), math.ceil(height / divisor)
  plan.blurWidth, plan.blurHeight = blurWidth, blurHeight
  local color = canvas(camera, "color", blurWidth, blurHeight, { dpiscale = 1 })
  local coc = canvas(camera, "coc", blurWidth, blurHeight, { dpiscale = 1 })
  local blurred = canvas(camera, "blurred", blurWidth, blurHeight, { dpiscale = 1 })
  local coverage = canvas(camera, "coverage", blurWidth, blurHeight, { dpiscale = 1 })
  scene:setFilter("linear", "linear")
  coc:setFilter("nearest", "nearest")
  g.origin()
  g.setScissor()
  g.setDepthMode()
  g.setStencilTest()
  g.setWireframe(false)
  g.setColorMask(true, true, true, true)
  g.setColor(1, 1, 1, 1)
  g.setBlendMode("replace", "premultiplied")
  local tilt, dof = plan.tilt, plan.dof
  local prepare = shader("prepare", plan)
  sendCoc(prepare, camera, tilt, dof, plan.largest, width, height, plan.scale)
  if plan.outline then
    sendOutline(prepare, camera, plan.outline, width, height, plan.scale)
  end
  if divisor > 1 then
    local spread = math.min(divisor, 4) / 4
    prepare:send("sampleOffset", { spread / width, spread / height })
  end
  pass(scene, color, coc, prepare, blurWidth / width, blurHeight / height)
  -- Keep the spiral's sample spacing near or under two blur pixels.
  local radius = plan.largest * height / divisor
  local samples = radius <= 2 and 12 or radius <= 4 and 24 or 48
  local bokeh = shader("bokeh", nil, samples)
  bokeh:send("cocMap", coc)
  bokeh:send("reach", { radius / blurWidth, radius / blurHeight })
  bokeh:send("radius", radius)
  pass(color, blurred, coverage, bokeh, 1, 1)
end

function Lens.draw(world, camera, renderSolid, items, paint, background, foliage, ramp, waters)
  local g = love.graphics
  local pixelHeight = camera.lensHeight
  local width, height
  if pixelHeight then
    height = pixelHeight
    width = math.max(1, math.floor(pixelHeight * camera.width / camera.height + 0.5))
  else
    width, height = math.ceil(camera.width), math.ceil(camera.height)
  end
  local tilt, dof = camera.tiltShift, camera.depthOfField
  if tilt and tilt.blur == 0 then
    tilt = nil
  end
  if dof and dof.blur == 0 then
    dof = nil
  end
  local outline = camera.outline
  local depthFormatName = (dof or outline) and readableDepthFormat()
  if not depthFormatName then
    dof, outline = nil, nil
  end
  if not ((tilt or dof) and canBlur()) then
    tilt, dof = nil, nil
  end
  local largest = math.max(tilt and tilt.blur or 0, dof and dof.blur or 0)
  local divisor = 1
  while largest * height / divisor > BLUR_PIXELS and divisor < 16 do
    divisor = divisor * 2
  end
  local blur = tilt ~= nil or dof ~= nil
  local plan = {
    width = width,
    height = height,
    -- A readable depth canvas cannot be multisampled in LÖVE 11.
    msaa = (dof or outline) and 0 or world.msaa,
    depthFormat = depthFormatName,
    blur = blur,
    tilt = tilt,
    dof = dof,
    outline = outline,
    largest = largest,
    divisor = divisor,
    waters = waters,
  }
  g.push("all")
  local ok, message =
    pcall(render, world, camera, renderSolid, items, paint, background, foliage, ramp, plan)
  g.pop()
  if not ok then
    error(message, 0)
  end
  local scene = camera.lensCanvases.scene
  local filter = pixelHeight and "nearest" or "linear"
  scene:setFilter(filter, filter)
  g.origin()
  g.setDepthMode()
  g.setWireframe(false)
  g.setColor(1, 1, 1, 1)
  g.setBlendMode("alpha", "premultiplied")
  if blur or outline then
    local canvases = camera.lensCanvases
    local composite = shader("composite", plan)
    composite:send("sceneSize", { width, height })
    composite:send("snap", pixelHeight and 1 or 0)
    if blur then
      canvases.blurred:setFilter("linear", "linear")
      canvases.coverage:setFilter("linear", "linear")
      sendCoc(composite, camera, plan.tilt, plan.dof, largest, width, height, plan.scale)
      composite:send("blurMap", canvases.blurred)
      composite:send("coverageMap", canvases.coverage)
      composite:send("blurTexel", { 1 / plan.blurWidth, 1 / plan.blurHeight })
      composite:send("scenePixels", largest * height)
    end
    if outline then
      sendOutline(composite, camera, outline, width, height, plan.scale)
    end
    g.setShader(composite)
  else
    g.setShader()
  end
  g.draw(scene, camera.x, camera.y, 0, camera.width / width, camera.height / height)
  g.setShader()
end

return Lens
