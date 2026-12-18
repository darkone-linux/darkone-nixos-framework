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

-- One wandering step on the ground, back toward the anchor when too far.
local function wander_step(s, max_dist)
	if random(3) > 1 then
		creatura.action_idle(s, random(2, 6), "stand")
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
			creatura.action_idle(s, 2, "stand")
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

-- Stops 4-6 nodes away; walks when close, flies past 8 nodes up or 24 away.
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
			elseif dist > 5 then
				local fast = dist > 12
				creatura.action_move(s, target, 2, "creatura:obstacle_avoidance",
					fast and winged_horse.speed.gallop / winged_horse.speed.walk or 1, fast and "run" or "walk")
			else
				creatura.action_idle(s, 1, "stand")
			end
		elseif not far and math.abs(up) <= 8 then
			winged_horse.descend(s)
		elseif dist > 6 then
			creatura.action_move(s, vector.offset(target, 0, 3, 0), 2, "winged_horse:fly", 1, "fly")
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
