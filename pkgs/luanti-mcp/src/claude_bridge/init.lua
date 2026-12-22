-- claude_bridge: runs the requests of the luanti-mcp bridge, each one for a player
-- the bridge names (default: `claude_bridge.player`, else `name`).
--
-- The mod long-polls the bridge (`/mod/next`), runs one request, posts the
-- result (`/mod/result`), polls again: the game server opens no port.
-- Boxes travel run-length encoded, x fastest then y then z:
-- `{min, max, palette = {names}, rle = {count, palette index (0-based), param2, ...}}`.

local http = core.request_http_api()
if not http then
	core.log("error", "[claude_bridge] not listed in secure.http_mods: disabled")
	return
end

local url = core.settings:get("claude_bridge.url") or "http://127.0.0.1:30202"
local default_owner = core.settings:get("claude_bridge.player") or core.settings:get("name") or "singleplayer"

-- Player of the running request: requests run one at a time.
local owner = default_owner
local dir = core.get_worldpath() .. "/claude"
core.mkdir(dir)
core.mkdir(dir .. "/tx")

-- One read or one chunk at a time: bounds the server step spent in Lua.
local MAX_VOLUME = 4000000

-- Written by the bridge at its first start, possibly after ours: read lazily.
local key
local function load_key()
	if not key then
		local f = io.open(dir .. "/mod.key", "r")
		if f then
			key = f:read("*l")
			f:close()
		end
	end
	return key
end

--------------------------------------------------------------------------------
-- Registry export, read by the bridge (catalog, colours, param2 rules)
--------------------------------------------------------------------------------

-- Extents of a fixed box, nil for a full cell: furniture spilling over a
-- neighbour, items hanging on a wall or a ceiling.
local function extent(box)
	if type(box) ~= "table" or box.type ~= "fixed" or type(box.fixed) ~= "table" then
		return nil
	end
	local list = type(box.fixed[1]) == "table" and box.fixed or { box.fixed }
	local e = { math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge }
	for _, b in ipairs(list) do
		for i = 1, 3 do
			e[i] = math.min(e[i], b[i], b[i + 3])
			e[i + 3] = math.max(e[i + 3], b[i], b[i + 3])
		end
	end
	return e
end

core.register_on_mods_loaded(function()
	local nodes = {}
	for name, def in pairs(core.registered_nodes) do
		local tile = def.tiles and def.tiles[1]
		if type(tile) == "table" then
			tile = tile.name or tile.image
		end
		local desc = def.description or ""
		nodes[#nodes + 1] = {
			name = name,
			desc = core.strip_colors(core.get_translated_string("en", desc)),
			groups = def.groups,
			drawtype = def.drawtype,
			paramtype2 = def.paramtype2,
			tile = type(tile) == "string" and tile or nil,
			palette = def.palette,
			light = def.light_source,
			liquid = def.liquidtype ~= "none" and def.liquidtype or nil,
			box = extent(def.selection_box) or extent(def.collision_box) or extent(def.node_box),
		}
	end
	local mods = {}
	for _, m in ipairs(core.get_modnames()) do
		mods[m] = core.get_modpath(m)
	end
	core.safe_file_write(dir .. "/nodes.json", core.write_json({ nodes = nodes, mods = mods }))
end)

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function player_or_fail()
	local player = core.get_player_by_name(owner)
	if not player then
		error(owner .. " is not connected")
	end
	return player
end

-- Sorted corners of `t.min`/`t.max`, volume checked.
local function box(t)
	local a, b = vector.new(t.min), vector.new(t.max)
	local mn = vector.new(math.min(a.x, b.x), math.min(a.y, b.y), math.min(a.z, b.z))
	local mx = vector.new(math.max(a.x, b.x), math.max(a.y, b.y), math.max(a.z, b.z))
	local volume = (mx.x - mn.x + 1) * (mx.y - mn.y + 1) * (mx.z - mn.z + 1)
	if volume > MAX_VOLUME then
		error("area too large: " .. volume .. " nodes, max " .. MAX_VOLUME)
	end
	return mn, mx
end

-- `fn` runs once every block of the box is loaded or generated.
local function with_area(mn, mx, fn)
	core.emerge_area(mn, mx, function(_, _, remaining)
		if remaining == 0 then
			fn()
		end
	end)
end

local function voxel_area(vm)
	local e1, e2 = vm:get_emerged_area()
	return VoxelArea:new({ MinEdge = e1, MaxEdge = e2 })
end

local function encode(vm, mn, mx)
	local area = voxel_area(vm)
	local data, p2d = vm:get_data(), vm:get_param2_data()
	local palette, index, rle = {}, {}, {}
	local last_i, last_p, run = -1, -1, 0
	for z = mn.z, mx.z do
		for y = mn.y, mx.y do
			local vi = area:index(mn.x, y, z)
			for _ = mn.x, mx.x do
				local c, p = data[vi], p2d[vi]
				local i = index[c]
				if not i then
					i = #palette
					palette[i + 1] = core.get_name_from_content_id(c)
					index[c] = i
				end
				if i == last_i and p == last_p then
					run = run + 1
				else
					if run > 0 then
						rle[#rle + 1], rle[#rle + 2], rle[#rle + 3] = run, last_i, last_p
					end
					last_i, last_p, run = i, p, 1
				end
				vi = vi + 1
			end
		end
	end
	if run > 0 then
		rle[#rle + 1], rle[#rle + 2], rle[#rle + 3] = run, last_i, last_p
	end
	return { min = mn, max = mx, palette = palette, rle = rle }
end

-- Writes an encoded box into `vm`. Palette entries "" and "ignore" keep the
-- current node; `on_node(pos)` is called for every node written.
local function decode(vm, enc, on_node)
	local area = voxel_area(vm)
	local data, p2d = vm:get_data(), vm:get_param2_data()
	local cids = {}
	for i, name in ipairs(enc.palette) do
		if name == "" or name == "ignore" then
			cids[i - 1] = false
		elseif core.registered_nodes[name] then
			cids[i - 1] = core.get_content_id(name)
		else
			cids[i - 1] = core.CONTENT_AIR -- Node of a removed mod
		end
	end
	local mn, mx = vector.new(enc.min), vector.new(enc.max)
	local rle, k, left, cid, p2 = enc.rle, 1, 0, false, 0
	for z = mn.z, mx.z do
		for y = mn.y, mx.y do
			local vi = area:index(mn.x, y, z)
			for x = mn.x, mx.x do
				if left == 0 then
					left, cid, p2 = rle[k], cids[rle[k + 1]], rle[k + 2]
					k = k + 3
				end
				if cid then
					data[vi], p2d[vi] = cid, p2
					if on_node then
						on_node(x, y, z, cid)
					end
				end
				left = left - 1
				vi = vi + 1
			end
		end
	end
	vm:set_data(data)
	vm:set_param2_data(p2d)
end

-- The game's own rule: an owned area enclosing the box, sub-areas
-- (`/add_owner`), open areas, `areas` priv. A co-owned area overlaps the
-- other owner's twin, so a plain owner check refuses both players.
local function check_protection(mn, mx)
	if not areas then
		return
	end
	local ok, id = areas:canInteractInArea(mn, mx, owner, true)
	if not ok then
		local a = areas.areas[id]
		error("area protected by: " .. a.owner .. " (" .. (a.name or id) .. ")")
	end
end

local function tx_path(tx, i)
	return dir .. "/tx/" .. tx .. "/" .. i .. ".json.zst"
end

local function save(path, t)
	assert(core.safe_file_write(path, core.compress(assert(core.write_json(t)), "zstd")), "cannot write " .. path)
end

local function load(path)
	local f = assert(io.open(path, "rb"), "missing snapshot " .. path)
	local s = f:read("*a")
	f:close()
	return core.parse_json(core.decompress(s, "zstd"))
end

local function check_tx(tx)
	if type(tx) ~= "string" or not tx:match("^[%w%-]+$") then
		error("bad transaction id")
	end
end

local function progress(label, i, n)
	if n >= 4 and i % math.ceil(n / 4) == 0 then
		core.chat_send_player(owner, ("[Claude] %s: %d %%"):format(label, math.floor(100 * i / n)))
	end
end

local function fetch_json(path, cb)
	http.fetch({ url = url .. path, timeout = 60, extra_headers = { "X-Claude-Key: " .. key } }, function(res)
		if not res.succeeded or res.code ~= 200 then
			return cb(nil, "bridge HTTP " .. tostring(res.code))
		end
		cb(core.parse_json(res.data))
	end)
end

--------------------------------------------------------------------------------
-- Operations: `ops.<name>(args, ctx)`, answer with `ctx.done(data)`; an error
-- raised inside `ctx.safe` callbacks answers a failure.
--------------------------------------------------------------------------------

local ops = {}

function ops.state(_, ctx)
	local player = player_or_fail()
	local pos = player:get_pos()
	local biome = core.get_biome_data(pos)
	local parent = player:get_attach()
	local others = {}
	for _, p in ipairs(core.get_connected_players()) do
		if p ~= player then
			others[#others + 1] = { name = p:get_player_name(), pos = vector.round(p:get_pos()) }
		end
	end
	ctx.done({
		pos = pos,
		yaw = player:get_look_horizontal(),
		pitch = player:get_look_vertical(),
		home = sethome and sethome.get(owner) or nil,
		biome = biome and core.get_biome_name(biome.biome) or nil,
		time = core.get_timeofday(),
		riding = parent and (parent:get_luaentity() or {}).name or nil,
		wield = player:get_wielded_item():get_name(),
		players = others,
	})
end

function ops.read(args, ctx)
	local mn, mx = box(args)
	with_area(mn, mx, ctx.safe(function()
		ctx.done(encode(VoxelManip(mn, mx), mn, mx))
	end))
end

function ops.entities(args, ctx)
	local player = player_or_fail()
	local list = {}
	for obj in core.objects_inside_radius(player:get_pos(), math.min(args.radius or 24, 64)) do
		local e = obj:get_luaentity()

		-- Dropped items and what hangs on the owner (wielded item view) are noise.
		if obj ~= player and obj:get_attach() ~= player and not (e and e.name == "__builtin:item") then
			local props = obj:get_properties()
			list[#list + 1] = {
				id = obj:get_guid(),
				name = e and e.name or "player",
				player = obj:is_player() and obj:get_player_name() or nil,
				pos = vector.round(obj:get_pos()),
				textures = props.textures,
				nametag = props.nametag ~= "" and props.nametag or nil,
				tamed = e and e.tamed or nil,
				owner = e and type(e.owner) == "string" and e.owner ~= "" and e.owner or nil,
				saddled = e and type(e._saddle) == "string" and e._saddle ~= "" or nil,
				child = e and e.child or nil,
			}
		end
	end
	ctx.done(list)
end

function ops.look(args, ctx)
	local player = player_or_fail()
	local eye = vector.offset(player:get_pos(), 0, player:get_properties().eye_height or 1.5, 0)
	local d = vector.subtract(vector.new(args.target), eye)
	player:set_look_horizontal(math.atan2(-d.x, d.z))
	player:set_look_vertical(-math.atan2(d.y, math.sqrt(d.x * d.x + d.z * d.z)))
	ctx.done({})
end

-- Right-click on a node as the owner, with what the owner holds: open a door,
-- sit on a chair, light a fire.
function ops.use_node(args, ctx)
	local player = player_or_fail()
	local pos = vector.round(vector.new(args.pos))
	local node = core.get_node(pos)
	local def = core.registered_nodes[node.name]
	if not (def and def.on_rightclick) then
		error(node.name .. " does nothing on right-click")
	end
	local pointed = { type = "node", under = pos, above = vector.offset(pos, 0, 1, 0) }
	local stack = def.on_rightclick(pos, node, player, player:get_wielded_item(), pointed)
	if stack then
		player:set_wielded_item(stack)
	end
	ctx.done({ node = core.get_node(pos).name })
end

-- Creative mode only: the item is created, not taken from an inventory.
function ops.hold(args, ctx)
	local player = player_or_fail()
	local stack = ItemStack(args.item or "")
	if not stack:is_empty() and not core.registered_items[stack:get_name()] then
		error("unknown item " .. stack:get_name())
	end
	if not core.is_creative_enabled(owner) then
		error("creative mode only")
	end
	player:set_wielded_item(stack)
	ctx.done({ holding = stack:get_name() })
end

-- The mount detaches its rider when it knows how (mobs reset animation).
function ops.dismount(_, ctx)
	local player = player_or_fail()
	local parent = player:get_attach()
	local e = parent and parent:get_luaentity()
	if e and e.detach then
		e:detach(player, { x = 0, y = 1, z = 0 })
	elseif parent then
		player:set_detach()
	end
	ctx.done({ was_riding = parent ~= nil })
end

-- A registered chat command, run as the owner with the owner's privileges.
function ops.command(args, ctx)
	local name, param = (args.cmd or ""):match("^/?(%S+)%s*(.*)$")
	local def = name and core.registered_chatcommands[name]
	if not def then
		error("unknown command: " .. tostring(name))
	end
	local allowed, missing = core.check_player_privs(owner, def.privs or {})
	if not allowed then
		error("missing privileges: " .. table.concat(missing, ", "))
	end

	-- WorldEdit (`//lua`…) answers through the chat, not the return value:
	-- what the owner is sent meanwhile is part of the answer.
	local said, send = {}, core.chat_send_player
	core.chat_send_player = function(to, text)
		if to == owner then
			said[#said + 1] = text
		end
		return send(to, text)
	end
	local ran, ok, message = pcall(def.func, owner, param)
	core.chat_send_player = send
	if not ran then
		error(ok, 0)
	end
	if type(message) == "string" then
		table.insert(said, 1, message)
	end
	for i, text in ipairs(said) do
		said[i] = core.strip_colors(core.get_translated_string("en", text))
	end
	ctx.done({ ok = ok ~= false, message = table.concat(said, "\n") })
end

-- Right-click on an entity, as the owner: the game applies its own rules
-- (a horse must be tamed and saddled to be ridden).
function ops.use_entity(args, ctx)
	local player = player_or_fail()
	local obj = core.objects_by_guid[args.id or ""]
	local e = obj and obj:get_luaentity()
	if not e then
		error("no entity " .. tostring(args.id))
	end
	if not e.on_rightclick then
		error(e.name .. " does nothing on right-click")
	end
	local target = obj:get_pos()
	if vector.distance(player:get_pos(), target) > 3 then
		player:set_pos(vector.offset(target, 1, 0, 0))
	end
	e:on_rightclick(player)
	ctx.done({ riding = player:get_attach() == obj })
end

-- Metadata as plain data: inventories hold ItemStack objects, JSON wants strings.
local function meta_table(pos)
	local t = core.get_meta(pos):to_table() or {}
	for _, list in pairs(t.inventory or {}) do
		for i, stack in ipairs(list) do
			list[i] = ItemStack(stack):to_string()
		end
	end
	return t
end

-- Writes a "before" snapshot back, metadata included.
local function restore(before)
	local mn, mx = box(before)
	for _, p in ipairs(core.find_nodes_with_meta(mn, mx)) do
		core.get_meta(p):from_table(nil)
	end
	local vm = VoxelManip(mn, mx)
	decode(vm, before)
	vm:write_to_map(true)
	for _, m in ipairs(before.meta or {}) do
		m.meta.fields = m.meta.fields or {}
		m.meta.inventory = m.meta.inventory or {}
		core.get_meta(m.pos):from_table(m.meta)
	end
end

-- Chunks fetched one by one from the bridge, each snapshotted on disk before
-- it is written. A failure restores the chunks already written: all or nothing.
function ops.apply(args, ctx)
	local mn, mx = box(args)
	check_tx(args.tx)
	check_protection(mn, mx)
	core.mkdir(dir .. "/tx/" .. args.tx)
	local placed, written = 0, {}

	local function fail(err)
		for k = #written, 1, -1 do
			pcall(restore, written[k])
		end
		ctx.fail(err)
	end
	local function guarded(fn)
		return function(...)
			local ok, err = pcall(fn, ...)
			if not ok then
				fail(err)
			end
		end
	end

	local function step(i)
		if i >= args.chunks then
			return ctx.done({ placed = placed })
		end
		fetch_json("/mod/chunk?tx=" .. args.tx .. "&i=" .. i, guarded(function(enc, err)
			assert(enc, err)
			local cmn, cmx = box(enc)
			with_area(cmn, cmx, guarded(function()
				local vm = VoxelManip(cmn, cmx)
				local before = encode(vm, cmn, cmx)
				before.meta = {}
				for _, p in ipairs(core.find_nodes_with_meta(cmn, cmx)) do
					before.meta[#before.meta + 1] = { pos = p, name = core.get_node(p).name, meta = meta_table(p) }
				end
				local path = tx_path(args.tx, i)
				save(path, { before = before })
				written[#written + 1] = before

				local constructs = {}
				decode(vm, enc, function(x, y, z, cid)
					placed = placed + 1
					local def = core.registered_nodes[core.get_name_from_content_id(cid)]
					if def and def.on_construct then
						constructs[#constructs + 1] = vector.new(x, y, z)
					end
				end)
				vm:write_to_map(true)

				-- VoxelManip keeps the metadata of replaced nodes and skips
				-- `on_construct` (chest inventories, signs, furnaces).
				for _, m in ipairs(before.meta) do
					if core.get_node(m.pos).name ~= m.name then
						core.get_meta(m.pos):from_table(nil)
					end
				end
				for _, p in ipairs(constructs) do
					local def = core.registered_nodes[core.get_node(p).name]
					if def and def.on_construct then
						pcall(def.on_construct, p)
					end
				end

				save(path, { before = before, after = encode(VoxelManip(cmn, cmx), cmn, cmx) })
				progress("construction", i + 1, args.chunks)
				core.after(0, step, i + 1)
			end))
		end))
	end
	step(0)
end

-- Adds `sign` × the node counts of an encoded box to `counts`.
local function count_nodes(enc, sign, counts)
	for k = 1, #enc.rle, 3 do
		local name = enc.palette[enc.rle[k + 1] + 1]
		counts[name] = (counts[name] or 0) + sign * enc.rle[k]
	end
end

-- Without `force`, only reports the chunks changed since the build, and the
-- node counts that moved (growth, players, flowing water).
function ops.undo(args, ctx)
	check_tx(args.tx)
	if not args.force then
		local changed, counts = 0, {}
		for i = 0, args.chunks - 1 do
			local after = load(tx_path(args.tx, i)).after
			local now = after and encode(VoxelManip(box(after)), box(after))
			if not now
				or table.concat(now.palette, ",") ~= table.concat(after.palette, ",")
				or table.concat(now.rle, ",") ~= table.concat(after.rle, ",") then
				changed = changed + 1
				if now then
					count_nodes(now, 1, counts)
					count_nodes(after, -1, counts)
				end
			end
		end
		if changed > 0 then
			local diff = {}
			for name, n in pairs(counts) do
				if n ~= 0 then
					diff[#diff + 1] = { name = name, n = n }
				end
			end
			table.sort(diff, function(a, b) return math.abs(a.n) > math.abs(b.n) end)
			local text = {}
			for k = 1, math.min(#diff, 8) do
				text[k] = string.format("%s %+d", diff[k].name, diff[k].n)
			end
			return ctx.done({ restored = false, changed = changed, diff = table.concat(text, ", ") })
		end
	end

	local function step(i)
		if i < 0 then
			return ctx.done({ restored = true })
		end
		restore(load(tx_path(args.tx, i)).before)
		progress("annulation", args.chunks - i, args.chunks)
		core.after(0, ctx.safe(step), i - 1)
	end
	step(args.chunks - 1)
end

--------------------------------------------------------------------------------
-- Long-poll loop
--------------------------------------------------------------------------------

local poll

local function post_result(id, ok, data)
	local body = core.write_json({ id = id, ok = ok, data = data })
		or core.write_json({ id = id, ok = false, data = "result not serialisable" })
	http.fetch({
		url = url .. "/mod/result",
		method = "POST",
		timeout = 30,
		extra_headers = { "X-Claude-Key: " .. key, "Content-Type: application/json" },
		data = body,
	}, function()
		core.after(0, poll)
	end)
end

local function handle(cmd)
	owner = type(cmd.player) == "string" and cmd.player or default_owner
	local replied = false
	local ctx = {}
	function ctx.done(data)
		if not replied then
			replied = true
			post_result(cmd.id, true, data)
		end
	end
	function ctx.fail(err)
		if not replied then
			replied = true

			-- `error()` prefixes "file:line: ": noise for the model.
			err = tostring(err):gsub("^[^:]+:%d+: ", "")
			core.log("warning", "[claude_bridge] " .. tostring(cmd.op) .. ": " .. tostring(err))
			post_result(cmd.id, false, tostring(err))
		end
	end
	function ctx.safe(fn)
		return function(...)
			local ok, err = pcall(fn, ...)
			if not ok then
				ctx.fail(err)
			end
		end
	end
	local op = ops[cmd.op]
	if not op then
		return ctx.fail("unknown operation " .. tostring(cmd.op))
	end
	ctx.safe(op)(cmd.args or {}, ctx)
end

poll = function()
	if not load_key() then
		return core.after(5, poll)
	end
	http.fetch({ url = url .. "/mod/next", timeout = 40, extra_headers = { "X-Claude-Key: " .. key }, quiet = true }, function(res)
		local cmd = res.succeeded and res.code == 200 and core.parse_json(res.data)
		if cmd then
			return handle(cmd)
		end

		-- 403: the bridge rotated its key; 204: nothing to do, poll again.
		if res.code == 403 then
			key = nil
		end
		core.after(res.succeeded and res.code == 204 and 0 or 5, poll)
	end)
end

core.after(1, poll)
