--!nonstrict
-- YubiKey sound volume — static bar icon
--
-- External state under $XDG_STATE_HOME/yubikey-sound/:
--   volume — integer 0-100 (polled; written on scroll)
--   muted  — created while muted, removed while unmuted
--
-- Bar behavior (no hover animation):
--   left click   -> toggle the controls panel ([[panel]] id "controls")
--   right click  -> toggle mute
--   scroll       -> adjust volume
--   glyph        -> "key" ("key-off" while muted); error color while no
--                   YubiKey is detected (lsusb poll)
--
-- Publishes a plain-data snapshot on the plugin state channel under
-- "yubikey" for the panel entry; the panel writes volume/mute itself and
-- bumps "yubikey_action" so this widget re-polls immediately.

local PANEL_ID = "introdus/yubikey-sound-notification:controls" -- keep in sync with plugin.toml
local POLL_MS = 1000
local PRESENCE_EVERY = 5 -- presence poll runs every Nth volume poll

local function stateHome()
    local xdg = noctalia.getenv("XDG_STATE_HOME")
    if xdg ~= nil and xdg ~= "" then
        return xdg
    end
    return noctalia.expandPath("~/.local/state")
end

local volumeFile = stateHome() .. "/yubikey-sound/volume"
local mutedFile = stateHome() .. "/yubikey-sound/muted"

local vol, muted = 0.5, false
local present, keyName = true, nil
local generation = 0
local wantedVolume, wantedMute = nil, nil
local writePending, pollPending, presencePending = false, false, false
local pollCount = 0
local writeFailed = false
local publishedSig, renderedSig = nil, nil
local iconSize = 16

local render, poll, pollPresence, flush, publish

local function clamp(v, low, high)
    return math.max(low, math.min(high, v))
end

local function percent()
    return math.floor(vol * 100 + 0.5)
end

local function loadSettings()
    local n = tonumber(noctalia.getConfig("icon_size"))
    if n ~= nil then
        iconSize = clamp(math.floor(n), 10, 32)
    end
end

local function tooltipText()
    local tip = muted and "Volume muted" or ("Volume " .. percent() .. "%")
    if not present then
        tip = tip .. "\nNo YubiKey detected"
    elseif keyName ~= nil then
        tip = tip .. "\n" .. keyName
    end
    if writeFailed then
        tip = tip .. "\nLast change failed"
    end
    return tip
end

publish = function()
    local snap = {
        volume = percent(),
        muted = muted,
        present = present,
        key_name = keyName,
    }
    local sig = snap.volume
        .. "|"
        .. tostring(snap.muted)
        .. "|"
        .. tostring(snap.present)
        .. "|"
        .. tostring(snap.key_name)
    if sig == publishedSig then
        return
    end
    publishedSig = sig
    noctalia.state.set("yubikey", snap)
end

poll = function()
    if pollPending or writePending or wantedVolume ~= nil or wantedMute ~= nil then
        return
    end
    pollPending = true
    local readGeneration = generation
    noctalia.runAsync(
        { "bash", "-c", "cat " .. volumeFile .. "; if [ -f " .. mutedFile .. " ]; then echo MUTED; fi" },
        function(result)
            pollPending = false
            if readGeneration ~= generation or writePending or wantedVolume ~= nil or wantedMute ~= nil then
                poll()
                return
            end
            if result.exitCode == 0 then
                local out = result.stdout or ""
                local value = tonumber(string.match(out, "(-?[%d%.]+)"))
                if value then
                    vol = clamp(value / 100, 0, 1) -- file is 0-100, internal state is 0-1
                    writeFailed = false
                end
                -- MUTE CONVENTION: file present = muted.
                muted = string.find(out, "MUTED", 1, true) ~= nil
                publish()
                render()
            end
        end,
        3000
    )
end

-- Presence + friendly name. grep exits 1 on no match but head always exits
-- 0, so presence is judged on output emptiness, not exitCode.
pollPresence = function()
    if presencePending then
        return
    end
    presencePending = true
    noctalia.runAsync({ "bash", "-c", 'lsusb | grep -iE "yubikey|yubico" | head -n 1' }, function(result)
        presencePending = false
        local line = noctalia.string.trim(result.stdout or "")
        if line ~= "" then
            present = true
            -- "Bus 001 Device 002: ID 1050:0407 Yubico YubiKey OTP+FIDO+CCID"
            local name = line:match(":%x%x%x%x:%x%x%x%x%s+(.+)$")
            keyName = name ~= nil and name or line
        else
            present = false
            keyName = nil
        end
        publish()
        render()
    end, 3000)
end

flush = function()
    if writePending then
        return
    end
    local command = nil
    if wantedMute ~= nil then
        -- MUTE CONVENTION: muting creates the file, unmuting removes it.
        command = muted and { "touch", mutedFile } or { "rm", "-f", mutedFile }
        wantedMute = nil
    elseif wantedVolume ~= nil then
        -- Changing the volume also clears the mute flag (unchanged convention).
        command = {
            "bash",
            "-c",
            "rm -f " .. mutedFile .. "; echo " .. tostring(wantedVolume) .. " > " .. volumeFile,
        }
        wantedVolume = nil
    end
    if command == nil then
        poll()
        return
    end
    writePending = true
    noctalia.runAsync(command, function(result)
        writePending = false
        if result.exitCode ~= 0 then
            writeFailed = true
            render()
        end
        flush()
    end, 3000)
end

local function requestVolume(value)
    vol = clamp(value, 0, 1)
    wantedVolume = percent()
    generation += 1
    render()
    flush()
end

local function requestMute(m)
    muted = m
    wantedMute = m
    generation += 1
    render()
    flush()
end

render = function()
    local glyphName = muted and "key-off" or "key"
    -- Plugged in: the configured colour (primary by default, as before the
    -- rewrite); muted: dimmed; no key: error.
    local color
    if not present then
        color = "error"
    elseif muted then
        color = "on_surface_variant"
    else
        local role = tostring(noctalia.getConfig("present_color") or "primary")
        color = role == "onsurface" and "on_surface" or role
    end
    local tip = tooltipText()
    local sig = glyphName .. "|" .. color .. "|" .. tip
    if sig == renderedSig then
        return
    end
    renderedSig = sig
    local container = barWidget.isVertical() and ui.column or ui.row
    barWidget.render(container({
        key = "root",
        align = "center",
        tooltip = tip,
        onClick = "onWidgetClick",
    }, {
        ui.glyph({ key = "glyph", name = glyphName, size = iconSize, color = color }),
    }))
end

function onWidgetClick()
    noctalia.togglePanel(PANEL_ID)
end

-- Widget-level capsule handler: the declarative-bar docs say widget-level
-- onClick/onRightClick still fire for the rest of the capsule. There is no
-- container-level onRightClick, so this is the only chrome-free way to
-- keep right-click mute.
function onRightClick()
    requestMute(not muted)
end

function onScroll(axis, steps)
    local n = tonumber(steps) or 0
    if axis ~= "vertical" or n == 0 then
        return
    end
    local up = n < 0
    if noctalia.getConfig("invert_scroll") == true then
        up = not up
    end
    local stepPct = tonumber(noctalia.getConfig("scroll_step")) or 2
    stepPct = clamp(stepPct, 1, 25)
    requestVolume(vol + (up and 1 or -1) * math.abs(n) * stepPct / 100)
end

noctalia.state.watch("yubikey_action", function()
    poll()
end)

function onConfigChanged()
    loadSettings()
    renderedSig = nil
    render()
end

function update()
    pollCount += 1
    poll()
    if pollCount % PRESENCE_EVERY == 0 then
        pollPresence()
    end
end

loadSettings()
render()
noctalia.setUpdateInterval(POLL_MS)
poll()
pollPresence()
