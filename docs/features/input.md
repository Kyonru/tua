---
icon: lucide/gamepad-2
---

# Input

`input({...})` creates a typed input player backed by
[Baton](https://github.com/tesselode/baton). Bind keys, mouse buttons, touch gestures and
controller inputs to names like `jump` and `move`. Tua checks those names
and infers whether a read returns one number or two.

Using [Screens](screens.md#give-a-screen-its-own-controls)? Assign the player
to the screen's `controls` field. The stack handles event forwarding, polling,
pause and cleanup. Read actions directly in the screen's `update` callback.

For standalone input, create the player once and call `controls:update()` near the
start of each `love.update`, then read values and edge states for that frame.
For short taps and scrolling, call [`controls:attach()`](#capture-short-taps)
once in `love.load`. Polling alone can miss a press and release between frames.
For a fixed-rate game, pass edges to the [FixedStep input buffer](fixed-step.md#preserve-input-between-ticks).

| Task | Start with… |
| --- | --- |
| Activate controls only while a scene is playing | [Screen controls](screens.md#give-a-screen-its-own-controls) |
| Define actions and directional movement | [Controls and pairs](#controls-and-pairs) |
| Catch a quick press and release between frames | [Automatic forwarding](#capture-short-taps) |
| Route events yourself | [Manual forwarding](#forward-events-manually) |
| Recognize taps, drags, flicks or two-finger gestures | [Touch gestures](#touch-gestures) |
| Scroll a menu or zoom smoothly | [Mouse wheel](#mouse-wheel) |
| Bind keyboard, mouse or controller inputs | [Source strings](#source-strings) |
| Track pointer movement for aiming | [Pointer position and movement](#pointer-position-and-movement) |
| Test a sequence of presses against the game | [Gameplay replay](../tooling/replay.md) |
| Read the complete runtime surface | [Runtime API](#runtime-api) |

=== "Luau source"

    ```tua
    local controls = input({
      controls = {
        left = { "key:left", "key:a", "axis:leftx-" },
        right = { "key:right", "key:d", "axis:leftx+" },
        up = { "key:up", "key:w", "axis:lefty-" },
        down = { "key:down", "key:s", "axis:lefty+" },
        confirm = { "key:return", "mouse:1", "button:a" },
      },
      pairs = {
        move = { "left", "right", "up", "down" },
      },
      joystick = love.joystick.getJoysticks()[1],
      deadzone = 0.25,
    })

    function love.load()
      controls:attach()
    end

    function love.update(dt: number)
      controls:update()

      local x, y = controls:get("move")
      if controls:pressed("confirm") then
        print("confirmed", x, y)
      end
    end
    ```

=== "Generated Lua"

    ```lua
    local __tua_input = require("baton").new
    local controls = __tua_input({
      controls = {
        left = { "key:left", "key:a", "axis:leftx-" },
        right = { "key:right", "key:d", "axis:leftx+" },
        up = { "key:up", "key:w", "axis:lefty-" },
        down = { "key:down", "key:s", "axis:lefty+" },
        confirm = { "key:return", "mouse:1", "button:a" },
      },
      pairs = {
        move = { "left", "right", "up", "down" },
      },
      joystick = love.joystick.getJoysticks()[1],
      deadzone = 0.25,
    })

    function love.load()
      controls:attach()
    end

    function love.update(dt)
      controls:update()

      local x, y = controls:get("move")
      if controls:pressed("confirm") then
        print("confirmed", x, y)
      end
    end
    ```

**Feature tour.** The tour shows named bindings and manually forwarded touch and wheel events.
Open
[`input.tua`](https://github.com/Kyonru/tua/blob/main/examples/features/src/input.tua).
See the [build and run instructions](../getting-started/examples.md#examplesfeatures).

```mermaid
flowchart LR
    Device["Keyboard / mouse / controller"] -->|Held values| Poll["controls:update()"]
    Device -->|Optional callbacks| Events["Taps and scrolling"]
    Events --> Poll
    Poll --> State["Frame's held values and edges"]
    State --> Game["Movement and actions"]
```

Poll once before reading the controls for the frame.

## Move a player and trigger an action

This standalone example combines continuous movement with a single action per
press. Put it in a LÖVE project's entry module. Hold WASD to move; press Space
to print a message. Movement uses `dt`, so the speed is measured in pixels per
second rather than pixels per frame.

```tua
local player = { x = 160, y = 120 }
local controls = input({
  controls = {
    left = { "key:a" },
    right = { "key:d" },
    up = { "key:w" },
    down = { "key:s" },
    interact = { "key:space" },
  },
  pairs = {
    move = { "left", "right", "up", "down" },
  },
})

function love.update(dt: number)
  controls:update()
  local x, y = controls:get("move")
  player.x = player.x + x * 180 * dt
  player.y = player.y + y * 180 * dt
  if controls:pressed("interact") then
    print("Interact at", player.x, player.y)
  end
end

function love.draw()
  love.graphics.circle("fill", player.x, player.y, 12)
end
```

Holding Space does not repeatedly trigger the action. Use `down("interact")`
instead if the action should run every frame while held. Merge these callbacks
with your existing update and draw functions when integrating the example.

## Capture short taps

To catch a quick Space tap in the example above, insert this before
`love.update`. If you already have a `love.load`, add the call there.

```tua
function love.load()
  controls:attach()
end
```

This forwards keyboard, mouse button, wheel, gamepad and joystick button
events. Keep calling `controls:update()` once per frame. Stick positions,
triggers, hats and pointer positions still use polling.

With event forwarding active, held bindings across devices contribute to the
same actions. Moving the mouse or pressing a key won't retrigger a held
gamepad button. Use `getActiveDevice()` to choose button prompts. Polling
alone keeps Baton's active-device filtering.

Attach each player that should receive events. Each player only accepts
controller buttons from its configured joystick. Keyboard and mouse events
go to every attached player and use that player's own bindings.

- Define your LÖVE callbacks before attaching. Tua records events first, then
  calls the existing handler once with its original arguments and return values.
- Attaching the same player twice is safe. Call `controls:detach()` when the
  player leaves. The last detach restores callbacks that Tua still owns.
- Replacing a callback after attaching bypasses automatic forwarding for that
  event. Use manual forwarding if your game changes handlers or needs to
  consume menu input before it reaches gameplay.

See [Starfall](../getting-started/examples.md#examplesstarfall) for one Start action shared by
Enter, Space, a click and gamepad A.

<a id="catch-short-keyboard-taps"></a>

## Forward events manually

Use this approach instead of attaching when you need to decide which player
gets an event. Forward both the press and release. For keyboard controls, pass
the scancode for layout-independent bindings and the repeat flag to ignore
repeated presses.

```tua
function love.keypressed(key: string, scancode: string, repeated: boolean)
  controls:keypressed(key, scancode, repeated)
end

function love.keyreleased(key: string, scancode: string)
  controls:keyreleased(key, scancode)
end
```

| LÖVE callback | Forward to the player |
| --- | --- |
| `love.mousepressed(x, y, button)` | `controls:mousepressed(button)` |
| `love.mousereleased(x, y, button)` | `controls:mousereleased(button)` |
| `love.gamepadpressed(joystick, button)` | `controls:gamepadpressed(joystick, button)` |
| `love.gamepadreleased(joystick, button)` | `controls:gamepadreleased(joystick, button)` |
| `love.joystickpressed(joystick, button)` | `controls:joystickpressed(joystick, button)` |
| `love.joystickreleased(joystick, button)` | `controls:joystickreleased(joystick, button)` |
| `love.wheelmoved(x, y)` | `controls:wheelmoved(x, y)` |

Gamepad buttons use names like `"a"`. Raw joystick buttons use numbers like
`1`. Mouse forwarding takes just the button number. Keep the callback's
coordinates for picking at click time.

## Read a tap

Both forwarding methods publish transitions on the next `update()`. This
table assumes the action was released at the previous update.

| What happened since the last update | `pressed` | `released` | `down` |
| --- | --- | --- | --- |
| Pressed and still held | true | false | true |
| Tapped and released | true | true | false |
| Tapped, released and pressed again | true | true | true |
| No input | false | false | false |

`get()`, `getRaw()` and `down()` use the final polled state. A tap can
trigger a jump without adding any held movement. Several taps in a frame set the
same two flags. Keep a separate event queue if order or counts matter.
While one binding holds an action down, pressing a second binding for that
action does not trigger another press. Forwarding updates directional pairs too.

See the [fixed-step example](https://github.com/Kyonru/tua/blob/main/examples/framework/fixed-step/src/main.tua)
for a jump that survives a frame with no simulation ticks.

## Controls And Pairs

Every key under `controls` becomes an exact input name. A control combines one
or more sources and returns a scalar value between 0 and 1:

```tua
local amount: number = controls:get("confirm")
```

Every key under `pairs` becomes an exact directional-pair name. The four
control names must be ordered left, right, up, down. A pair returns two values:

```tua
local x, y = controls:get("move") -- both inferred as number
```

Tua completes these names in pair declarations and in `get`, `getRaw`, `down`,
`pressed`, and `released` calls. Unknown static names and pair references are
reported before the game runs.

Name controls after player actions (`jump`, `confirm`, `move`) rather than
device details. A keyboard key and a controller button can then drive the same
action without changing gameplay code.

For an inspected development run, enable the **Input** category in the Runtime
Inspector to see the active device, bindings, and sampled control and pair
values. The monitor reads the current Baton player; it does not change input
polling or add instrumentation to game builds and packages. Short press and
release edges can occur between snapshots.

!!! warning "Pair order is significant"
    Baton calculates x and y from `{ left, right, up, down }`. Tua validates
    that exactly four known controls are present but does not reinterpret their
    order.

## Source Strings

Sources use Baton's `kind:value` format. Tua validates literal sources and
completes values from the configured LOVE 11.x API catalog. Invalid sources,
unknown control names in pairs, and invalid deadzones report `TL5008`.

| Source | Meaning | Example |
| --- | --- | --- |
| `key:<KeyConstant>` | Keyboard key | `"key:return"` |
| `sc:<Scancode>` | Layout-independent keyboard scancode | `"sc:w"` |
| `mouse:<button>` | Numeric mouse button | `"mouse:1"` |
| `touch:<gesture>` | Gesture from an attached or manually fed [Touch](#touch-gestures) recognizer | `"touch:tap"` |
| `wheel:<direction>` | Scroll up, down, left or right | `"wheel:up"` |
| `axis:<axis><+|->` | Gamepad axis or numeric joystick axis direction | `"axis:leftx-"` |
| `button:<button>` | Gamepad button or numeric joystick button | `"button:a"` |
| `hat:<hat><direction>` | Numeric joystick hat and LOVE hat direction | `"hat:1u"` |

Keyboard and mouse sources work without a joystick. Axis, button, and hat
sources use the optional LOVE `Joystick` assigned in the configuration:

```tua
local joysticks = love.joystick.getJoysticks()

local controls = input({
  controls = {
    jump = { "key:space", "button:a" },
  },
  joystick = joysticks[1],
})
```

## Touch gestures

Use `Touch.new` alone for contact paths, or pass an `input` player to map
gestures to named actions. Only projects that reference `Touch` need its
runtime. Plain Lua can use `require("tuatouch")`.

```tua
local controls = input({
  controls = {
    select = { "key:return", "button:a", "touch:tap" },
    inspect = { "touch:hold" },
    throw = { "touch:flick" },
  },
})
local gestures = Touch.new({
  controls = controls,
  mouse = true,
  capture = function(x: number, y: number): string
    return if y > love.graphics.getHeight() * 0.8 then "cards" else "lane"
  end,
})

function love.load()
  controls:attach()
  gestures:attach()
end

function love.update(dt: number)
  gestures:update(dt)
  controls:update()
  if controls:pressed("select") then
    print("Selected")
  end
  for _, event in ipairs(gestures:events()) do
    if event.owner == "lane" and event.kind == "flick" then
      print(event.vx, event.vy, #event.points)
    end
  end
end
```

Update gestures before the player each frame. With [Screens](screens.md),
update gestures before the stack and let the stack update its player.
Covering a screen that no longer receives input or leaving it cancels
contacts and pauses touch input until the player becomes active again.
`controls:attach()` alone does not recognize gestures. The optional
`mouse = true` routes a real left mouse button through the same recognizer.
Attached players ignore synthetic mouse clicks from touch while the recognizer
is attached. Use one recognizer per player. Call `gestures:detach()` to stop
listening and cancel its active contacts.

| Source | When it fires |
| --- | --- |
| `touch:press` | Held while any contact is down. |
| `touch:tap` | Press and release on lift within the movement and hold limits. |
| `touch:hold` | Held after `holdTime` (default 0.45 seconds) until drag or lift. |
| `touch:drag` | Held after moving farther than `slop` (default 0.02 of the shorter window dimension). |
| `touch:flick` | Press and release when a drag ends at or above `flickSpeed` (default 0.8 shorter window dimensions per second). |
| `touch:pinch` | Held once two fingers change their separation beyond the movement threshold. |
| `touch:pan` | Held once their midpoint moves beyond the threshold. |

The optional `capture(x, y)` runs on press. Its string becomes the contact's
`owner` until lift, even if the finger crosses another target. Named actions
combine contacts across owners. Check events to route an action to a specific
owner. A second finger with the primary contact's owner forms a pair, suppressing
single-finger taps and flicks. The second press and subsequent events from
the two contacts have `paired = true`. Cancel any single-finger interaction
on that press and ignore paired releases for that interaction. A pair can
pan and pinch together. The recognizer compares positions once per update
and on lift so moving both fingers together preserves their separation.
Lifting either finger ends both actions. `gestures:pointer()` returns primary x, y and down.
Another finger never inherits the primary contact.

`gestures:events()` returns the latest frame's ordered raw events
(`press`, `move`, `release`, `cancel`) and recognized gestures. Each event
includes a numeric `id`, `primary`, `mouse`, `owner`, `kind`, `time` in seconds,
window coordinates `x` and `y`, and a shared stroke path `points` with timed
positions. The path grows until release. Velocity `vx`, `vy` and `speed` use
pixels per second. Pan events carry incremental midpoint changes in `dx` and
`dy`. Multiply the current zoom by a pinch event's `scale`.

For manual input, forward `press(id, x, y)`, `move(id, x, y)` and
`release(id, x, y)` with an optional fourth timestamp in LÖVE timer seconds.
Call `cancel()` on interruption. Automatic attachment handles focus loss and
resize. Use `gestures:draw()` in `love.draw` to inspect active paths and owners.
Start `gestures:record()` before a stroke, keep the normalized samples from
`gestures:stopRecording()` and pass them to `gestures:play(samples)`.
Playback advances with `update(dt)`. Samples preserve the mouse flag. A hold
fires at its deadline even when one update also consumes the following drag.
For scripted tests use
[`ctx.touch`](../tooling/replay.md).

## Mouse wheel

Use a named direction to step through a menu. For smooth zoom or scrolling,
read the summed horizontal and vertical movement with `wheelDelta()`.

```tua
local controls = input({
  controls = {
    nextItem = { "wheel:down" },
    previousItem = { "wheel:up" },
  },
})

function love.load()
  controls:attach()
end

function love.update(dt: number)
  controls:update()
  if controls:pressed("nextItem") then
    print("Next item")
  end
  local dx, dy = controls:wheelDelta()
  if dx ~= 0 or dy ~= 0 then
    print("Scroll", dx, dy)
  end
end
```

Positive x scrolls right and positive y scrolls up. Each direction acts like
a short tap. A wheel-only action reports both `pressed` and `released` and
never stays down. Opposite scrolls can trigger both directions even when
their deltas cancel. The totals preserve fractions and reset on the next
update. Neither wheel method requires `pointer = true`.

## Pointer Position And Movement

Set `pointer = true` to cache the mouse position once per input update:

```tua
local controls = input({
  controls = {
    fire = { "mouse:1", "button:rightshoulder" },
  },
  pointer = true,
})

function love.update(dt: number)
  controls:update()

  local mouseX, mouseY = controls:pointer()
  local mouseDX, mouseDY = controls:pointerDelta()
end
```

`pointer()` returns window coordinates in pixels. `pointerDelta()` returns the
change since the previous `update()`, with `0, 0` before the first update.
Mouse movement makes `getActiveDevice()` return `"kbm"`. Pointer tracking uses
one `love.mouse.getPosition()` call per update and does not allocate. When it
is disabled, input updates do not poll the mouse position; calling either
pointer method reports that tracking is not enabled.

Pointer coordinates are deliberately separate from directional pairs. This
keeps one stable meaning for `controls:get("aim")`: a normalized gamepad vector
in the `-1..1` range. For mouse aiming, convert the pointer through the active
camera and calculate the direction from the player or weapon position—the
input runtime cannot know that world-space origin.

```tua
local aimX, aimY = controls:get("aim")
if controls:getActiveDevice() == "kbm" then
  local mouseX, mouseY = controls:pointer()
  local worldX, worldY = camera:toWorld(mouseX, mouseY)
  aimX, aimY = worldX - player.x, worldY - player.y

  local length = math.sqrt(aimX * aimX + aimY * aimY)
  if length > 0 then
    aimX, aimY = aimX / length, aimY / length
  end
end
```

## Runtime API

| Method | Result |
| --- | --- |
| `update()` | Poll all sources and update frame state. |
| `attach()` | Start automatic LÖVE event forwarding. |
| `detach()` | Stop forwarding events automatically for this player. |
| `mousepressed(button)`, `mousereleased(button)` | Forward a numeric mouse button. |
| `gamepadpressed(joystick, button)`, `gamepadreleased(joystick, button)` | Forward a named gamepad button. |
| `joystickpressed(joystick, button)`, `joystickreleased(joystick, button)` | Forward a numeric joystick button. |
| `wheelmoved(x, y)` | Forward a horizontal and vertical scroll event. |
| `wheelDelta()` | Read accumulated scroll for the latest update as two numbers. |
| `keypressed(key, scancode?, repeated?)` | Record a keyboard press for the next update. A true repeat flag skips the event. |
| `keyreleased(key, scancode?)` | Record a keyboard release for the next update. |
| `get(name)` | Scalar control value or pair x and y after the deadzone. |
| `getRaw(name)` | Scalar control value or pair x and y before the deadzone. |
| `down(name)` | Whether the control or pair is held. |
| `pressed(name)` | Whether the latest update observed at least one press. |
| `released(name)` | Whether the latest update observed at least one release. |
| `getActiveDevice()` | `"kbm"`, `"joy"`, `"touch"`, or `"none"`. |
| `pointer()` | Cached mouse position as window-space x and y. Requires `pointer = true`. |
| `pointerDelta()` | Mouse movement since the previous update. Requires `pointer = true`. |

Call `update()` once near the start of each `love.update`. Separate `input`
instances are useful for local multiplayer or for keeping gameplay and menu
controls independent.

`deadzone` defaults to `0.5`. `squareDeadzone = true` applies the threshold to
each pair axis independently; the default radial deadzone uses the pair's
length.

## Builds And Overrides

`input({...})` lowers to an ordinary Baton constructor:

```lua
local __tua_input = require("baton").new
local controls = __tua_input({
  -- unchanged configuration
})
```

`tua build` writes the bundled MIT-licensed `baton.lua` only when generated Lua
requires it. A project-provided `src/baton.lua` is copied instead and is never
overwritten. Event forwarding and wheel input are Tua extensions to Baton. A
replacement needs to implement the methods your game calls. For automatic
screen controls, use the bundled player or a replacement that also supports
the screen lifecycle hook `_screenInput(active)`.

An explicit `input` binding also disables the helper for the remainder of that
file:

```tua
local input = require("project_input")
local controls = input({ controls = {} })
```

!!! info "Static configuration provides exact names"
    A table literal passed directly to `input` derives exact control names,
    pair names, completion, and scalar-versus-pair returns. Computed
    configurations remain valid through the generic `Input` type, but Tua does
    not execute Lua code to discover dynamic names.

## Common polling mistakes

- Call `update()` once per frame, before reading actions. Polling repeatedly can
  consume a press or release edge before gameplay code observes it.
- Use `pressed()` for one-time actions and `down()` for behavior that continues
  while the control is held.
- Keep pause-menu and gameplay input in separate players when they need
  independent bindings or update policies. Continue polling the menu while
  gameplay is paused.
- Enable `pointer = true` only when pointer samples are needed. Pointer methods
  return values cached by `update()`; they do not poll on demand.
