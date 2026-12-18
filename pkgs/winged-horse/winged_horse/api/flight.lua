-- Flight: takeoff, landing, hovering, AI flying (adapted from Draconis, MIT).

local GRAVITY = -9.8
local DESCENT = 4
local MAX_ROLL = 0.5

-- Signed angle from a to b, in -pi..pi.
local function angle_diff(a, b)
	return math.atan2(math.sin(b - a), math.cos(b - a))
end

local function anim_seconds(self, name)
	local a = self.animations[name]
	return (a.range.y - a.range.x) / a.speed
end

-- Turn toward a yaw and bank into the turn; flight only.
function winged_horse.tilt_to(self, yaw, rate)
	local rot = self.object:get_rotation()
	if not rot then return end
	local step = math.min(self.dtime * (rate or 2), 1)
	local d = angle_diff(rot.y, yaw)
	local roll = math.max(-MAX_ROLL, math.min(MAX_ROLL, -d / 2))
	self.object:set_rotation({ x = 0, y = rot.y + d * step, z = rot.z + (roll - rot.z) * step })
end

local function level(self)
	self.object:set_rotation({ x = 0, y = self.object:get_yaw() or 0, z = 0 })
end

function winged_horse.set_landed(self, landed)
	self.is_landed = self:memorize("is_landed", landed)
end

-- Rise about `height` nodes during the second half of the takeoff animation.
function winged_horse.action_takeoff(self, height)
	height = height or 4
	local duration = anim_seconds(self, "takeoff")
	local timer, start = duration, nil
	winged_horse.set_landed(self, false)
	self:set_action(function(s)
		local pos = s.object:get_pos()
		if not pos then return end
		if not start then
			start = pos.y
			s:halt()
			s:animate("takeoff")
		end
		timer = timer - s.dtime
		if timer < duration / 2 then
			s:set_gravity(0)
			s:set_forward_velocity(0)
			s:set_vertical_velocity(pos.y - start < height and height / (duration / 2) or 0)
		end
		if timer <= 0 then
			s:set_vertical_velocity(0)
			s:animate("hover")
			return true
		end
	end)
end

function winged_horse.action_land(self)
	local timer = anim_seconds(self, "land")
	winged_horse.set_landed(self, true)
	self:set_gravity(GRAVITY)
	self:set_forward_velocity(0)
	level(self)
	self:animate("land")
	self:set_action(function(s)
		timer = timer - s.dtime
		return timer <= 0
	end)
end

function winged_horse.action_hover(self, time)
	local timer = time or 1
	self:set_action(function(s)
		s:set_gravity(0)
		s:set_forward_velocity(0)
		s:set_vertical_velocity(0)
		s:animate("hover")
		timer = timer - s.dtime
		return timer <= 0
	end)
end

-- One step of a straight descent; lands on the ground or on water.
function winged_horse.descend(self)
	if self.touching_ground or self.in_liquid then
		winged_horse.action_land(self)
		return
	end
	self:set_gravity(0)
	self:set_forward_velocity(0)
	self:set_vertical_velocity(-DESCENT)
	self:animate("hover")
end

-- AI flight toward a goal, steering around obstacles (Draconis fly_simple).
creatura.register_movement_method("winged_horse:fly", function(self)
	local steer_to
	local steer_timer = 0
	self:set_gravity(0)
	return function(s, goal, speed_factor)
		local pos = s.object:get_pos()
		if not pos then return end
		if vector.distance(pos, goal) < s.width + 1 then
			s:halt()
			return true
		end
		steer_timer = steer_timer - s.dtime
		if steer_timer <= 0 then
			steer_timer = 0.25
			steer_to = creatura.get_context_steering(s, goal, 4)
		end
		local dir = steer_to or vector.direction(pos, goal)
		local speed = winged_horse.speed.fly * (speed_factor or 1)
		s:set_forward_velocity(speed)
		s:set_vertical_velocity(speed * dir.y)
		winged_horse.tilt_to(s, core.dir_to_yaw(dir), 2)
	end
end)

-- Brings a riderless horse down, whatever its order.
creatura.register_utility("winged_horse:fly_to_land", function(self)
	self:set_utility(function(s)
		if s:get_action() then return end
		if s.is_landed then return true end
		winged_horse.descend(s)
	end)
end)
