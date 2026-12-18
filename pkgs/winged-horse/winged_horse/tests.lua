-- mtt tests (spec § 3.9): `just test winged_horse` in the dev sandbox.
-- No fake-player library on the server: riders and punchers are stubs.

local ORIGIN = vector.new(16, 200, 16)
local SIZE = 16

local function stub_player(name, inv)
	local attached
	local p = { ctrl = {}, pitch = 0 }
	p.is_player = function() return true end
	p.is_valid = function() return true end
	p.get_player_name = function() return name end
	p.get_player_control = function() return p.ctrl end
	p.get_look_horizontal = function() return 0 end
	p.get_look_vertical = function() return p.pitch end
	p.set_eye_offset = function() end
	p.get_wielded_item = function() return ItemStack() end
	p.get_inventory = function() return inv end
	p.get_pos = function() return ORIGIN end
	p.get_attach = function() return attached end
	p.set_attach = function(_, parent) attached = parent end
	p.set_detach = function() attached = nil end
	p.set_properties = function() end
	p.set_look_horizontal = function() end
	p.set_pos = function(_, pos) p.pos = pos end
	return p
end

-- Poll `cond` every 0.2 s, then run `next`; fails after `timeout` seconds.
local function wait_until(cond, timeout, msg, next)
	local t = 0
	local function poll()
		if cond() then return next() end
		t = t + 0.2
		assert(t <= timeout, msg)
		core.after(0.2, poll)
	end
	poll()
end

local function snapshot()
	local nodes = {}
	for x = 0, SIZE - 1 do
		for y = -1, SIZE - 1 do
			for z = 0, SIZE - 1 do
				table.insert(nodes, core.get_node(vector.offset(ORIGIN, x, y, z)).name)
			end
		end
	end
	return table.concat(nodes, ",")
end

-- Empty box over a stone floor, its block forceloaded, then `next()`.
local function arena(next)
	local p2 = vector.offset(ORIGIN, SIZE - 1, SIZE - 1, SIZE - 1)
	core.emerge_area(vector.offset(ORIGIN, 0, -1, 0), p2, function(_, _, remaining)
		if remaining > 0 then return end

		-- Without players no block is active: objects would not step.
		core.forceload_block(vector.offset(ORIGIN, 8, 0, 8), true)
		local floor, air = {}, {}
		for x = 0, SIZE - 1 do
			for z = 0, SIZE - 1 do
				table.insert(floor, vector.offset(ORIGIN, x, -1, z))
				for y = 0, SIZE - 1 do
					table.insert(air, vector.offset(ORIGIN, x, y, z))
				end
			end
		end
		core.bulk_set_node(air, { name = "air" })
		core.bulk_set_node(floor, { name = "mcl_core:stone" })
		next()
	end)
end

mtt.register("winged_horse: coat draw and texture", function(callback)
	assert(winged_horse.draw_coat(function() return 1 end) == "gold")
	assert(winged_horse.draw_coat(function(n) return n end) == "white")
	assert(winged_horse.draw_marking(function() return 1 end) == "none")
	local tex = winged_horse.texture("bay", "socks")
	assert(tex:find("winged_horse_coat.png^[multiply:#7d4b27", 1, true) == 1)
	assert(tex:find("winged_horse_socks.png", 1, true) and tex:find("winged_horse_details.png$"))
	callback()
end)

mtt.register("winged_horse: egg, ownership, riding, flight, persistence", {
	timeout = 60,
	func = function(callback)
		arena(function()
			local before = snapshot()

			-- The egg spawns a horse owned by whoever placed it, anchored there.
			local inv = core.create_detached_inventory("winged_horse_test", {})
			inv:set_size("main", 4)
			local owner = stub_player("wh_owner", inv)
			local spot = vector.offset(ORIGIN, 8, 0, 8)
			local egg = core.registered_items["winged_horse:egg"]
			egg.on_place(ItemStack("winged_horse:egg"), owner,
				{ type = "node", under = vector.offset(spot, 0, -1, 0), above = spot })
			local h
			for _, obj in ipairs(core.get_objects_inside_radius(spot, 2)) do
				local e = obj:get_luaentity()
				if e and e.name == "winged_horse:horse" then h = e end
			end
			assert(h, "no horse spawned")
			assert(h.owner == "wh_owner" and vector.distance(h.anchor, spot) < 1)
			assert(winged_horse.coats[h.coat] and h.marking and h.is_landed)

			-- Nobody else rides it; punches do nothing.
			local intruder = stub_player("wh_intruder")
			h.on_rightclick(h, intruder)
			assert(not h.rider, "intruder mounted")
			h.on_punch(h, intruder)
			h:hurt(100)
			assert(h.object:get_pos() and h.hp == h.max_health, "horse hurt")

			-- Jump takes off; backward, or forward while looking down, lands.
			assert(winged_horse.try_mount(h, owner) and h.rider == owner)
			local function flight(descent, pitch, next)
				local start = h.object:get_pos().y
				owner.ctrl, owner.pitch = { jump = true }, 0
				wait_until(function()
					return not h.is_landed and not h:get_action() and h.object:get_pos().y > start + 2
				end, 5, "no takeoff", function()
					assert(h._movement_data.gravity == 0, "gravity in flight")
					owner.ctrl, owner.pitch = descent, pitch
					wait_until(function() return h.is_landed and not h:get_action() end, 10, "no landing", function()
						assert(h._movement_data.gravity < 0, "no gravity on the ground")
						owner.ctrl, owner.pitch = {}, 0
						next()
					end)
				end)
			end

			-- Then sneak dismounts.
			flight({ down = true }, 0, function() flight({ up = true }, 0.8, function()
					owner.ctrl = { sneak = true }
					wait_until(function() return not h.rider end, 3, "no dismount", function()
						owner.ctrl = {}
						local hp = h.object:get_pos()
						assert(owner.pos and vector.distance(owner.pos, vector.new(hp.x, owner.pos.y, hp.z)) >= 1,
							"rider left inside the horse")
						assert(snapshot() == before, "nodes changed")

						-- Same state after a save and a reload.
						local copy = core.add_entity(h.object:get_pos(), "winged_horse:horse", h:get_staticdata())
						local c = copy:get_luaentity()
						assert(c.owner == h.owner and c.coat == h.coat and c.marking == h.marking)
						assert(c.order == h.order and c.is_landed and vector.equals(c.anchor, h.anchor))
						copy:remove()

						-- Punches never return it to the egg: the menu does, once confirmed.
						owner.ctrl = { sneak = true }
						h.on_punch(h, owner)
						assert(h.object:get_pos(), "punch removed the horse")
						winged_horse.show_menu(h, owner)
						winged_horse.receive_fields(owner, "winged_horse:menu", { egg = "1" })
						assert(h.object:get_pos(), "removed without confirmation")
						winged_horse.receive_fields(owner, "winged_horse:egg", { egg_yes = "1", quit = "true" })
						assert(not h.object:get_pos(), "horse not removed")
						assert(inv:contains_item("main", "winged_horse:egg"), "egg not returned")
						callback()
					end)
				end)
			end)
		end)
	end,
})

mtt.register("winged_horse: steps back from a ledge", {
	timeout = 30,
	func = function(callback)
		arena(function()

			-- Floor up to x = 8; facing +x at 8.4, both front hooves hang over the drop.
			local drop = {}
			for x = 9, SIZE - 1 do
				for z = 0, SIZE - 1 do
					table.insert(drop, vector.offset(ORIGIN, x, -1, z))
				end
			end
			core.bulk_set_node(drop, { name = "air" })
			local start = vector.offset(ORIGIN, 8.4, -0.5, 8)
			local h = core.add_entity(start, "winged_horse:horse"):get_luaentity()
			h.object:set_yaw(-math.pi / 2)
			winged_horse.set_order(h, "stay")
			assert(winged_horse.hooves_in_void(start, -math.pi / 2) == 2)
			wait_until(function()
				return winged_horse.hooves_in_void(h.object:get_pos(), h.object:get_yaw()) <= 1
			end, 10, "still over the ledge", function()
				assert(vector.distance(h.object:get_pos(), start) < 2, "went too far")
				h.object:remove()
				callback()
			end)
		end)
	end,
})

mtt.register("winged_horse: two horses on one spot move apart", {
	timeout = 30,
	func = function(callback)
		arena(function()
			local spot = vector.offset(ORIGIN, 8, -0.5, 8)
			local a = core.add_entity(spot, "winged_horse:horse"):get_luaentity()
			local b = core.add_entity(vector.offset(spot, 0.2, 0, 0), "winged_horse:horse"):get_luaentity()
			winged_horse.set_order(a, "stay")
			winged_horse.set_order(b, "stay")
			wait_until(function()
				return vector.distance(a.object:get_pos(), b.object:get_pos()) > 1
			end, 10, "horses still overlap", function()
				assert(a._step or b._step, "no step back")
				a.object:remove()
				b.object:remove()
				callback()
			end)
		end)
	end,
})
