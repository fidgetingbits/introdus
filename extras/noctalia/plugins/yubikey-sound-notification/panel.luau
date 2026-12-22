--!nonstrict
-- YubiKey sound controls - the [[panel]] entry ("controls") opened from the bar widget.
--
-- Everything sound-related goes through the `yubikey-sound` CLI that the introdus
-- yubikey-touch-detector module installs:
--   yubikey-sound status --json   merged Nix manifest + runtime overrides + rotation state
--   yubikey-sound <command> ...   volume, mute, next/prev, pin, enable/disable, set, play
-- The panel never edits the JSON files itself, so it stays in step with whatever
-- the daemon will actually do on the next touch.
--
-- Key presence comes from the bar widget, which polls lsusb and publishes a plain
-- snapshot under the "yubikey" state key. After changing volume or mute the panel
-- bumps "yubikey_action" so the widget re-reads immediately.

local CLI = "yubikey-sound"
local POLL_MS = 1000
local SERVICE_EVERY = 5 -- detector service check runs every Nth poll

local ROTATION_MODES = { "every", "count", "daily", "never" }
local ROTATION_LABELS = {
	"Every touch",
	"After N touches",
	"Daily (calendar days)",
	"Never (manual only)",
}
local SELECTIONS = { "sequential", "shuffle" }
local SELECTION_LABELS = { "In order", "Shuffle" }

local status = nil -- decoded `status --json`
local statusError = nil -- last read/parse failure
local commandError = nil -- last failed mutation (stderr)
local refreshPending, refreshAgain = false, false
local key = noctalia.state.get("yubikey") or {}
local serviceState = nil -- "active", "inactive", ...
local pollCount = 0
local draftVolume = nil -- slider value while dragging, 0-100
local MAX_GAIN = 200 -- matches yubikey-sound's MAX_GAIN
local gainOpenId = nil -- sound whose per-sound volume slider is showing
local draftGain = nil -- that slider's value while dragging
local cliMissing = false
local keys = nil -- `yubikey-sound keys --json`: { serial, device, name? } per plugged-in key
local keysError = nil
local restarting = false

local render, refresh

local function clamp(v, low, high)
	return math.max(low, math.min(high, v))
end

local function indexOf(list, value)
	for i, v in ipairs(list) do
		if v == value then
			return i
		end
	end
	return nil
end

local function serviceName()
	local name = noctalia.getConfig("service_name")
	if type(name) ~= "string" or name == "" then
		return "yubikey-touch-detector"
	end
	return name
end

local function firstLine(text)
	text = noctalia.string.trim(text or "")
	return text:match("^[^\n]*") or text
end

-- ── CLI plumbing ─────────────────────────────────────────────────────────────

refresh = function()
	if refreshPending then
		refreshAgain = true
		return
	end
	if not noctalia.commandExists(CLI) then
		cliMissing = true
		render()
		return
	end
	cliMissing = false
	refreshPending = true
	noctalia.runAsync({ CLI, "status", "--json" }, function(result)
		refreshPending = false
		if result.exitCode == 0 then
			local decoded, err = noctalia.json.decode(result.stdout or "")
			if decoded ~= nil then
				status = decoded
				statusError = nil
			else
				statusError = "Cannot parse status: " .. tostring(err)
			end
		else
			statusError = firstLine(result.stderr) ~= "" and firstLine(result.stderr) or "yubikey-sound status failed"
		end
		if refreshAgain then
			refreshAgain = false
			refresh()
		end
		render()
	end, 5000)
end

-- Run `yubikey-sound <args...>` and refresh afterwards. `notifyWidget` bumps the
-- shared action key so the bar icon picks up volume/mute changes right away.
local function cli(args, notifyWidget, timeoutMs)
	local argv = { CLI }
	for _, a in ipairs(args) do
		table.insert(argv, a)
	end
	noctalia.runAsync(argv, function(result)
		if result.exitCode ~= 0 then
			commandError = firstLine(result.stderr) ~= "" and firstLine(result.stderr)
				or ("yubikey-sound " .. args[1] .. " failed")
		else
			commandError = nil
		end
		if notifyWidget then
			noctalia.state.set("yubikey_action", noctalia.nowMs())
		end
		refresh()
	end, timeoutMs or 5000)
end

-- `play` blocks until the clip ends, so give it room for the longer ones.
local CONTROLS_WIDTH = 340
local PLAY_TIMEOUT_MS = 15000

local pollService

-- Nicknames come from the Nix `keys` option (nix-config's yubikey.identifiers),
-- matched by serial via ykman. Only rerun when presence changes: ykman is slow.
local function pollKeys()
	if cliMissing or key.present == false then
		keys = {}
		render()
		return
	end
	noctalia.runAsync({ CLI, "keys", "--json" }, function(result)
		if result.exitCode == 0 then
			local decoded = noctalia.json.decode(result.stdout or "")
			keys = decoded or {}
			keysError = nil
		else
			keys = nil
			keysError = firstLine(result.stderr)
		end
		render()
	end, 10000)
end

local function soundServiceName()
	return serviceName() .. "-sound"
end

-- The detector sometimes stops passing events on; restarting both units is
-- the usual fix (the sound unit Requires the detector, so order matters little).
local function restartServices()
	restarting = true
	render()
	noctalia.runAsync(
		{ "systemctl", "--user", "restart", serviceName() .. ".service", soundServiceName() .. ".service" },
		function(result)
			restarting = false
			if result.exitCode ~= 0 then
				commandError = firstLine(result.stderr) ~= "" and firstLine(result.stderr) or "restart failed"
			else
				commandError = nil
			end
			pollService()
			refresh()
		end,
		15000
	)
end

local function copyNix()
	noctalia.runAsync({ CLI, "export-nix" }, function(result)
		if result.exitCode ~= 0 then
			commandError = firstLine(result.stderr) ~= "" and firstLine(result.stderr) or "export-nix failed"
			render()
			return
		end
		if noctalia.copyToClipboard(result.stdout or "", "text/plain") then
			noctalia.notify("YubiKey sounds", "Copied the panel's changes as Nix")
		else
			commandError = "Could not copy to the clipboard"
			render()
		end
	end, 5000)
end

pollService = function()
	noctalia.runAsync({ "systemctl", "--user", "is-active", serviceName() }, function(result)
		local state = noctalia.string.trim(result.stdout or "")
		serviceState = state ~= "" and state or "unknown"
		render()
	end, 3000)
end

-- ── Formatting ───────────────────────────────────────────────────────────────

local function soundById(id)
	if status == nil or id == nil then
		return nil
	end
	for _, s in ipairs(status.sounds or {}) do
		if s.id == id then
			return s
		end
	end
	return nil
end

local function rotationText(rot)
	if rot == nil then
		return ""
	end
	if rot.mode == "count" then
		return "every " .. tostring(rot.count) .. " touches"
	elseif rot.mode == "daily" then
		local days = rot.days or 1
		return days == 1 and "daily" or ("every " .. tostring(days) .. " days")
	elseif rot.mode == "never" then
		return "manual"
	end
	return "every touch"
end

local function nextChangeText()
	if status == nil then
		return ""
	end
	if status.pin ~= nil then
		return "Pinned, rotation paused"
	end
	local nc = status.next_change
	if nc == nil then
		return "Stays until changed by hand"
	end
	if nc.after_plays ~= nil then
		if nc.after_plays <= 0 then
			return "Switches on the next touch"
		end
		return "Switches after " .. tostring(nc.after_plays) .. " more touch" .. (nc.after_plays == 1 and "" or "es")
	end
	if nc.on_date ~= nil then
		return "Switches on " .. tostring(nc.on_date)
	end
	return ""
end

local function shortDevice(device)
	-- "YubiKey 5C NFC (5.4.3) [OTP+FIDO+CCID]" -> "YubiKey 5C NFC"
	local short = (device or ""):gsub("%s*%b().*$", "")
	return noctalia.string.trim(short)
end

local function keyText()
	if key.present == false then
		return "No YubiKey detected", "error", nil
	end
	if keys ~= nil and #keys > 0 then
		local names, details = {}, {}
		for _, k in ipairs(keys) do
			table.insert(names, k.name or shortDevice(k.device))
			table.insert(details, shortDevice(k.device) .. " · " .. tostring(k.serial))
		end
		return table.concat(names, ", "), "on_surface", table.concat(details, ", ")
	end
	local detail = keysError
	if key.key_name ~= nil and key.key_name ~= "" then
		return key.key_name, "on_surface", detail
	end
	return "YubiKey", "on_surface", detail
end

local function serviceText()
	if serviceState == nil then
		return "Checking touch detector…", "on_surface_variant"
	elseif serviceState == "active" then
		return "Touch detector running", "on_surface_variant"
	end
	return "Touch detector " .. serviceState, "error"
end

-- ── Sections ─────────────────────────────────────────────────────────────────

local function section(title, children)
	local body = { ui.label({ text = title, fontSize = 12, fontWeight = "bold", color = "primary" }) }
	for _, c in ipairs(children) do
		table.insert(body, c)
	end
	return ui.column({ gap = 6, padding = 10, fill = "surface_container/0.4", radius = 10 }, body)
end

local function headerSection()
	local name, nameColor, detail = keyText()
	local svc, svcColor = serviceText()
	if restarting then
		svc, svcColor = "Restarting touch detector…", "on_surface_variant"
	end
	local muted = status ~= nil and status.muted
	local info = {
		ui.label({ text = name, fontSize = 14, fontWeight = "bold", color = nameColor, maxLines = 1 }),
	}
	if detail ~= nil and detail ~= "" then
		table.insert(info, ui.label({ text = detail, fontSize = 10, color = "on_surface_variant", maxLines = 1 }))
	end
	table.insert(info, ui.label({ text = svc, fontSize = 11, color = svcColor, maxLines = 1 }))
	return ui.row({ gap = 10, align = "center" }, {
		ui.glyph({ name = key.present == false and "key-off" or "key", size = 26, color = key.present == false and "error" or "primary" }),
		ui.column({ gap = 2, flexGrow = 1 }, info),
		ui.button({
			key = "restart",
			glyph = "refresh",
			variant = serviceState ~= nil and serviceState ~= "active" and "destructive" or "ghost",
			tooltip = "Restart the touch detector and sound services",
			enabled = not restarting,
			onClick = restartServices,
		}),
		ui.button({
			key = "mute",
			glyph = muted and "volume-off" or "volume",
			variant = muted and "destructive" or "ghost",
			tooltip = muted and "Unmute YubiKey sounds" or "Mute YubiKey sounds",
			enabled = status ~= nil,
			onClick = function()
				cli({ muted and "unmute" or "mute" }, true)
			end,
		}),
	})
end

local function volumeSection()
	local volume = draftVolume or (status and status.volume) or 100
	local muted = status ~= nil and status.muted
	return section("Volume", {
		ui.row({ gap = 8, align = "center" }, {
			ui.glyph({ name = muted and "volume-off" or "volume-2", size = 18, color = muted and "error" or "on_surface" }),
			ui.slider({
				key = "volume",
				min = 0,
				max = 100,
				step = 1,
				value = volume,
				flexGrow = 1,
				controlSize = "sm",
				enabled = status ~= nil,
				onChange = function(value)
					local v = tonumber(value)
					if v ~= nil then
						draftVolume = clamp(math.floor(v + 0.5), 0, 100)
						render()
					end
				end,
				onDragEnd = function()
					if draftVolume ~= nil then
						local v = draftVolume
						draftVolume = nil
						-- Setting the volume also unmutes, same as the bar widget.
						cli({ "volume", tostring(v) }, true)
					end
				end,
			}),
			ui.label({ text = muted and "muted" or (tostring(volume) .. "%"), fontSize = 12, width = 44 }),
		}),
	})
end

local function nowPlayingSection()
	local current = status and soundById(status.current)
	local pinned = status and soundById(status.pin)
	local shown = pinned or current
	local title = shown and shown.description or "Nothing played yet"
	local sub = nextChangeText()
	if current ~= nil and pinned == nil then
		sub = "Played " .. tostring(status.plays or 0) .. "× · " .. sub
	end
	return section("Current sound", {
		ui.row({ gap = 8, align = "center" }, {
			ui.column({ gap = 2, flexGrow = 1 }, {
				ui.label({ text = title, fontSize = 13, fontWeight = "bold", maxLines = 2 }),
				ui.label({ text = sub, fontSize = 11, color = "on_surface_variant", maxLines = 1 }),
			}),
			ui.button({
				key = "prev",
				glyph = "player-skip-back",
				variant = "ghost",
				controlSize = "sm",
				tooltip = "Previous sound",
				enabled = status ~= nil,
				onClick = function()
					cli({ "prev" })
				end,
			}),
			ui.button({
				key = "play",
				glyph = "player-play",
				variant = "ghost",
				controlSize = "sm",
				tooltip = "Preview",
				enabled = shown ~= nil,
				onClick = function()
					cli({ "play", shown.id }, false, PLAY_TIMEOUT_MS)
				end,
			}),
			ui.button({
				key = "next",
				glyph = "player-skip-forward",
				variant = "ghost",
				controlSize = "sm",
				tooltip = "Next sound",
				enabled = status ~= nil,
				onClick = function()
					cli({ "next" })
				end,
			}),
		}),
	})
end

local function setRotation(rot)
	cli({ "set", "rotation", noctalia.json.encode(rot) })
end

local function rotationSection()
	local rot = (status and status.rotation) or { mode = "every" }
	local selection = (status and status.selection) or "sequential"
	local modeIndex = (indexOf(ROTATION_MODES, rot.mode) or 1) - 1
	local selIndex = (indexOf(SELECTIONS, selection) or 1) - 1
	local rows = {
		ui.row({ gap = 8, align = "center" }, {
			ui.label({ text = "Switch", fontSize = 12, width = 56 }),
			ui.select({
				key = "rotation-mode",
				options = ROTATION_LABELS,
				selectedIndex = modeIndex,
				controlSize = "sm",
				flexGrow = 1,
				enabled = status ~= nil,
				onChange = function(index)
					local mode = ROTATION_MODES[(tonumber(index) or 0) + 1]
					if mode == nil or mode == rot.mode then
						return
					end
					if mode == "count" then
						setRotation({ mode = "count", count = rot.count or 3 })
					elseif mode == "daily" then
						setRotation({ mode = "daily", days = rot.days or 1 })
					else
						setRotation({ mode = mode })
					end
				end,
			}),
		}),
	}
	if rot.mode == "count" or rot.mode == "daily" then
		local field = rot.mode == "count" and "count" or "days"
		local n = rot[field] or 1
		local unit = rot.mode == "count" and (n == 1 and "touch" or "touches") or (n == 1 and "day" or "days")
		local function step(delta)
			local nr = { mode = rot.mode }
			nr[field] = clamp(n + delta, 1, 999)
			setRotation(nr)
		end
		table.insert(
			rows,
			ui.row({ gap = 8, align = "center" }, {
				ui.label({ text = "Every", fontSize = 12, width = 56 }),
				ui.button({ key = "n-minus", glyph = "minus", variant = "outline", controlSize = "sm", enabled = n > 1, onClick = function()
					step(-1)
				end }),
				ui.label({ text = tostring(n) .. " " .. unit, fontSize = 12, width = 72, textAlign = "center" }),
				ui.button({ key = "n-plus", glyph = "plus", variant = "outline", controlSize = "sm", onClick = function()
					step(1)
				end }),
				ui.spacer({ flexGrow = 1 }),
			})
		)
	end
	table.insert(
		rows,
		ui.row({ gap = 8, align = "center" }, {
			ui.label({ text = "Order", fontSize = 12, width = 56 }),
			ui.select({
				key = "selection",
				options = SELECTION_LABELS,
				selectedIndex = selIndex,
				controlSize = "sm",
				flexGrow = 1,
				enabled = status ~= nil,
				onChange = function(index)
					local sel = SELECTIONS[(tonumber(index) or 0) + 1]
					if sel ~= nil and sel ~= selection then
						cli({ "set", "selection", sel })
					end
				end,
			}),
		})
	)
	table.insert(
		rows,
		ui.row({ gap = 8, align = "center" }, {
			ui.label({ text = "Stop the sound when the key is touched", fontSize = 12, flexGrow = 1 }),
			ui.toggle({
				key = "stop-on-touch",
				checked = status == nil or status.stop_on_touch ~= false,
				enabled = status ~= nil,
				onChange = function(value)
					cli({ "set", "stop_on_touch", value == "true" and "true" or "false" })
				end,
			}),
		})
	)
	return section("Rotation", rows)
end

local function soundRow(s)
	local isCurrent = status.current == s.id
	local isPinned = status.pin == s.id
	local notes = { rotationText(s.rotation) }
	if s.source == "user" then
		table.insert(notes, "added at runtime")
	end
	if not s.exists then
		table.insert(notes, "file missing")
	end
	if s.overridden ~= nil and #s.overridden > 0 then
		table.insert(notes, "changed here")
	end
	local nameColor = (not s.enabled or not s.exists) and "on_surface_variant" or (isCurrent and "primary" or "on_surface")
	local gainOpen = gainOpenId == s.id
	local gainChanged = s.overridden ~= nil and table.find(s.overridden, "gain") ~= nil
	local main = ui.row({ gap = 6, align = "center", paddingV = 2 }, {
		ui.toggle({
			key = "enabled-" .. s.id,
			checked = s.enabled,
			onChange = function(value)
				cli({ value == "true" and "enable" or "disable", s.id })
			end,
		}),
		ui.column({ gap = 0, flexGrow = 1, tooltip = s.file }, {
			ui.label({
				text = (isCurrent and "▶ " or "") .. s.description,
				fontSize = 12,
				fontWeight = isCurrent and "bold" or "normal",
				color = nameColor,
				maxLines = 1,
			}),
			ui.label({
				text = table.concat(notes, " · "),
				fontSize = 10,
				color = s.exists and "on_surface_variant" or "error",
				maxLines = 1,
			}),
		}),
		ui.button({
			key = "gain-" .. s.id,
			text = tostring(s.gain or 100) .. "%",
			variant = gainOpen and "secondary" or "ghost",
			controlSize = "sm",
			fontSize = 11,
			tooltip = "This sound's volume, relative to the main volume",
			onClick = function()
				draftGain = nil
				gainOpenId = if gainOpen then nil else s.id
				render()
			end,
		}),
		ui.button({
			key = "play-" .. s.id,
			glyph = "player-play",
			variant = "ghost",
			controlSize = "sm",
			tooltip = "Preview",
			enabled = s.exists,
			onClick = function()
				cli({ "play", s.id }, false, PLAY_TIMEOUT_MS)
			end,
		}),
		ui.button({
			key = "pin-" .. s.id,
			glyph = isPinned and "pinned-off" or "pin",
			variant = isPinned and "primary" or "ghost",
			controlSize = "sm",
			tooltip = isPinned and "Unpin (resume rotation)" or "Always play this one",
			enabled = s.enabled and s.exists,
			onClick = function()
				if isPinned then
					cli({ "unpin" })
				else
					cli({ "pin", s.id })
				end
			end,
		}),
	})
	if not gainOpen then
		return ui.column({ key = "sound-" .. s.id, gap = 0 }, { main })
	end
	local gain = draftGain or s.gain or 100
	return ui.column({ key = "sound-" .. s.id, gap = 2, paddingV = 2, fill = "surface_container/0.6", radius = 8 }, {
		main,
		ui.row({ gap = 6, align = "center", paddingH = 6 }, {
			ui.glyph({ name = "adjustments", size = 14, color = "on_surface_variant" }),
			ui.slider({
				key = "gain-slider-" .. s.id,
				min = 0,
				max = MAX_GAIN,
				step = 5,
				value = gain,
				flexGrow = 1,
				controlSize = "sm",
				onChange = function(value)
					local v = tonumber(value)
					if v ~= nil then
						draftGain = clamp(math.floor(v / 5 + 0.5) * 5, 0, MAX_GAIN)
						render()
					end
				end,
				onDragEnd = function()
					if draftGain ~= nil then
						local v = draftGain
						draftGain = nil
						cli({ "gain", s.id, tostring(v) })
					end
				end,
			}),
			ui.label({ text = tostring(gain) .. "%", fontSize = 11, width = 40 }),
			ui.button({
				key = "gain-reset-" .. s.id,
				glyph = "arrow-back-up",
				variant = "ghost",
				controlSize = "sm",
				tooltip = "Back to the Nix value",
				enabled = gainChanged,
				onClick = function()
					cli({ "gain", s.id, "reset" })
				end,
			}),
		}),
	})
end

local function soundsSection()
	local rows = {}
	local enabled = 0
	for _, s in ipairs(status.sounds or {}) do
		if s.enabled then
			enabled += 1
		end
		table.insert(rows, soundRow(s))
	end
	local title = "Sounds (" .. tostring(enabled) .. " of " .. tostring(#(status.sounds or {})) .. " on)"
	return ui.column({ gap = 6, padding = 10, fill = "surface_container/0.4", radius = 10, flexGrow = 1 }, {
		ui.label({ text = title, fontSize = 12, fontWeight = "bold", color = "primary" }),
		ui.scroll({ key = "sounds", gap = 2, flexGrow = 1 }, rows),
	})
end

local function messages()
	local out = {}
	local function add(text)
		table.insert(out, ui.label({ text = text, fontSize = 11, color = "error", maxLines = 2 }))
	end
	if commandError ~= nil then
		add(commandError)
	end
	if statusError ~= nil then
		add(statusError)
	end
	if status ~= nil then
		for _, w in ipairs(status.warnings or {}) do
			add(w)
		end
	end
	return out
end

render = function()
	if cliMissing then
		panel.render(ui.column({ gap = 12, padding = 16, flexGrow = 1 }, {
			headerSection(),
			ui.label({
				text = "The yubikey-sound command is not on PATH. Enable introdus.services.yubikey-touch-detector with notificationSound = true.",
				fontSize = 12,
				color = "error",
			}),
		}))
		return
	end
	-- Two columns: controls on the left, the long sound list on the right. The
	-- root must flexGrow so the panel's fixed height reaches the ui.scroll;
	-- without it the column sizes to its content and the list never scrolls.
	local controls = { headerSection(), volumeSection() }
	if status ~= nil then
		table.insert(controls, nowPlayingSection())
		table.insert(controls, rotationSection())
	else
		table.insert(controls, ui.label({ text = "Loading sounds…", fontSize = 12, color = "on_surface_variant" }))
	end
	for _, m in ipairs(messages()) do
		table.insert(controls, m)
	end
	table.insert(controls, ui.spacer({ flexGrow = 1 }))
	if status ~= nil and status.overridden ~= nil then
		local changed = #status.overridden
		for _, s in ipairs(status.sounds or {}) do
			if s.overridden ~= nil and #s.overridden > 0 or s.source == "user" then
				changed += 1
			end
		end
		if changed > 0 then
			table.insert(
				controls,
				ui.row({ gap = 8, align = "center" }, {
					ui.label({
						text = tostring(changed) .. " change" .. (changed == 1 and "" or "s") .. " here",
						fontSize = 11,
						color = "on_surface_variant",
						flexGrow = 1,
					}),
					ui.button({
						key = "copy-nix",
						text = "Copy as Nix",
						glyph = "copy",
						variant = "outline",
						controlSize = "sm",
						tooltip = "Copy these changes as a home-manager snippet, to make them permanent",
						onClick = copyNix,
					}),
					ui.button({
						key = "reset",
						text = "Reset to Nix",
						variant = "outline",
						controlSize = "sm",
						tooltip = "Drop every runtime override and rotation state",
						onClick = function()
							cli({ "reset", "--overrides", "--state" })
						end,
					}),
				})
			)
		end
	end
	local columns = { ui.column({ gap = 10, width = CONTROLS_WIDTH }, controls) }
	if status ~= nil then
		table.insert(columns, soundsSection())
	end
	panel.render(ui.row({ gap = 14, padding = 14, flexGrow = 1 }, columns))
end

-- ── Lifecycle ────────────────────────────────────────────────────────────────

noctalia.state.watch("yubikey", function(value)
	local wasPresent = key.present
	key = value or {}
	if key.present ~= wasPresent then
		pollKeys()
	end
	render()
end)

function onOpen(_context)
	key = noctalia.state.get("yubikey") or {}
	commandError = nil
	draftVolume = nil
	draftGain = nil
	pollCount = 0
	render()
	refresh()
	pollService()
	pollKeys()
	noctalia.setUpdateInterval(POLL_MS)
end

function update()
	pollCount += 1
	-- Skip while dragging, so a poll never yanks the slider back.
	if draftVolume == nil and draftGain == nil then
		refresh()
	end
	if pollCount % SERVICE_EVERY == 0 then
		pollService()
	end
end

function onConfigChanged()
	pollService()
	render()
end
