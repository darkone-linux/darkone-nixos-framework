-- Riderless behaviour: four exclusive orders (spec § 3.6).
-- Follow and fly-and-roost adapted from Draconis (MIT).

local random = math.random
local radius = winged_horse.radius

winged_horse.orders = { "stay", "follow", "ground", "free" }
winged_horse.default_order = "ground"

-- Choosing an order also anchors the horse where it stands.
function winged_horse.set_order(self, order)
	self.order = self:memorize("order", order)
	self.anchor = self:memorize("anchor", self.object:get_pos())
	self:clear_utility()
end

local function horizontal_dir(from, to)
	local d = vector.subtract(to, from)
	d.y = 0
	return vector.length(d) > 0 and vector.normalize(d) or nil
end

-- Hooves, in nodes from the centre: forward, sideways (model units x 0.85).
local HOOVES = { { 0.62, 0.19 }, { 0.62, -0.19 }, { -0.63, 0.19 }, { -0.63, -0.19 } }

local function walkable(pos)
	local def = core.registered_nodes[core.get_node(pos).name]
	return def ~= nil and def.walkable
end

-- Hooves with no walkable node under them, standing at `pos` facing `yaw`.
function winged_horse.hooves_in_void(pos, yaw)
	local fx, fz = -math.sin(yaw), math.cos(yaw)
	local n = 0
	for _, h in ipairs(HOOVES) do
		if not walkable({ x = pos.x + fx * h[1] + fz * h[2], y = pos.y - 0.2, z = pos.z + fz * h[1] - fx * h[2] }) then
			n = n + 1
		end
	end
	return n
end

local function stands_at(pos)
	return walkable(vector.offset(pos, 0, -0.2, 0))
		and not walkable(vector.offset(pos, 0, 0.5, 0)) and not walkable(vector.offset(pos, 0, 1.5, 0))
end

-- Nearest stance with at most one hoof in the void: a step of up to 1.5
-- nodes keeping its facing, else a quarter turn in place (narrow path).
local function find_footing(pos, yaw)
	local fx, fz = -math.sin(yaw), math.cos(yaw)
	local best, best_d
	for f = -1.5, 1.5, 0.5 do
		for side = -1, 1, 0.5 do
			local d = f * f + side * side
			local p = vector.new(pos.x + fx * f + fz * side, pos.y, pos.z + fz * f - fx * side)
			if d > 0 and (not best or d < best_d) and stands_at(p) and winged_horse.hooves_in_void(p, yaw) <= 1 then
				best, best_d = p, d
			end
		end
	end
	if best then return best, yaw end
	for _, turn in ipairs({ math.pi / 2, -math.pi / 2 }) do
		if winged_horse.hooves_in_void(pos, yaw + turn) <= 1 then return pos, yaw + turn end
	end
end

-- Walks to `goal` and turns to `yaw`, backing up or sidestepping if need be.
local function action_settle(self, goal, yaw)
	local timer = 3
	self:set_action(function(s)
		local pos, vel = s.object:get_pos(), s.object:get_velocity()
		if not pos then return end
		timer = timer - s.dtime
		local d = vector.new(goal.x - pos.x, 0, goal.z - pos.z)
		local dist = vector.length(d)
		local turned = math.abs(math.sin((s.object:get_yaw() - yaw) / 2)) < 0.05
		if timer <= 0 or (dist < 0.05 and turned) then
			s.object:set_velocity(vector.new(0, vel.y, 0))
			return true
		end
		local v = dist < 0.05 and vector.zero() or vector.multiply(d, math.min(1.5 / dist, 1 / s.dtime))
		s.object:set_velocity(vector.new(v.x, vel.y, v.z))
		s:turn_to(yaw, 3)
		s:animate("walk")
	end)
end

-- Rest, riderless; first off a ledge when more than one hoof is over the
-- void. No firm stance within reach: it stays.
local function rest(s, time)
	local pos, yaw = s.object:get_pos(), s.object:get_yaw()
	if s.is_landed and s.touching_ground and winged_horse.hooves_in_void(pos, yaw) > 1 then
		local goal, goal_yaw = find_footing(pos, yaw)
		if goal then
			action_settle(s, goal, goal_yaw)
			return
		end
	end
	creatura.action_idle(s, time, "stand")
end

-- One wandering step on the ground, back toward the anchor when too far.
local function wander_step(s, max_dist)
	if random(3) > 1 then
		rest(s, random(2, 6))
		return
	end
	local pos = s.object:get_pos()
	local anchor = s.anchor or pos
	local back = vector.distance(pos, anchor) > max_dist and horizontal_dir(pos, anchor)
	local goal = s:get_wander_pos(2, 5, back or nil)
	creatura.action_move(s, goal, 4, "creatura:obstacle_avoidance", 0.4, "walk")
end

creatura.register_utility("winged_horse:stay", function(self)
	self:set_utility(function(s)
		if s.order ~= "stay" then return true end
		if not s:get_action() then
			rest(s, 2)
		end
	end)
end)

creatura.register_utility("winged_horse:ground", function(self)
	self:set_utility(function(s)
		if s.order ~= "ground" then return true end
		if not s:get_action() then
			wander_step(s, radius.ground)
		end
	end)
end)

local FOLLOW_STOP, FOLLOW_START = 3.5, 8

-- Point FOLLOW_STOP nodes short of the target, on the horse's side.
local function short_of(pos, target, up)
	local back = horizontal_dir(target, pos) or vector.new(0, 0, 0)
	return vector.offset(vector.add(target, vector.multiply(back, FOLLOW_STOP)), 0, up, 0)
end

-- Comes within 3.5 nodes, past 8; walks when close, flies past 8 nodes up or
-- 24 away.
-- Owner gone: the horse stays (Draconis' flight_allowed typo not carried over).
creatura.register_utility("winged_horse:follow", function(self)
	self:set_utility(function(s)
		if s.order ~= "follow" then return true end
		local owner = s.owner and core.get_player_by_name(s.owner)
		if not owner then
			winged_horse.set_order(s, "stay")
			return true
		end
		if s:get_action() then return end
		local pos, target = s.object:get_pos(), owner:get_pos()
		local dist = vector.distance(pos, target)
		local up = target.y - pos.y
		local far = up > 8 or dist > 24
		if s.is_landed then
			if far then
				winged_horse.action_takeoff(s)
			elseif dist > FOLLOW_START then
				local fast = dist > 16
				creatura.action_move(s, short_of(pos, target, 0), 2, "creatura:obstacle_avoidance",
					fast and winged_horse.speed.gallop / winged_horse.speed.walk or 1, fast and "run" or "walk")
			else
				rest(s, 1)
			end
		elseif not far and math.abs(up) <= 8 then
			winged_horse.descend(s)
		elseif dist > FOLLOW_START then
			creatura.action_move(s, short_of(pos, target, 3), 2, "winged_horse:fly", 1, "fly")
		else
			winged_horse.action_hover(s, 1)
		end
	end)
end)

-- Alternates 10-120 s on the ground and in the air, within its radius,
-- about 10 nodes above the anchor.
creatura.register_utility("winged_horse:free", function(self)
	local timer = random(10, 120)
	self:set_utility(function(s)
		if s.order ~= "free" then return true end
		timer = timer - s.dtime
		if s:get_action() then return end
		local pos = s.object:get_pos()
		local anchor = s.anchor or pos
		if s.is_landed then
			if timer <= 0 then
				timer = random(10, 120)
				winged_horse.action_takeoff(s)
			else
				wander_step(s, radius.free)
			end
		elseif timer <= 0 then
			winged_horse.descend(s)
			if s.is_landed then
				timer = random(10, 120)
			end
		else
			local a = random() * 2 * math.pi
			local r = random() * radius.free
			local goal = vector.offset(anchor, math.cos(a) * r, 10 + random(-3, 3), math.sin(a) * r)
			creatura.action_move(s, goal, 6, "winged_horse:fly", 1, "fly")
		end
	end)
end)

-- Riding wins; a riderless horse in the air comes down, except when its
-- order flies on its own.
local function order_score(order)
	return function(self)
		if self.rider or self.order ~= order then return 0 end
		return 0.1, { self }
	end
end

winged_horse.utility_stack = {
	{ utility = "winged_horse:stay", get_score = order_score("stay") },
	{ utility = "winged_horse:ground", get_score = order_score("ground") },
	{ utility = "winged_horse:follow", get_score = order_score("follow") },
	{ utility = "winged_horse:free", get_score = order_score("free") },
	{
		utility = "winged_horse:fly_to_land",
		get_score = function(self)
			if self.rider or self.is_landed or self.order == "follow" or self.order == "free" then
				return 0
			end
			return 0.5, { self }
		end,
	},
	{
		utility = "winged_horse:mount",
		get_score = function(self)
			return self.rider and 1 or 0, { self }
		end,
	},
}
