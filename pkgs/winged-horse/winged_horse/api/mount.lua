-- Riding: attach, piloting loop on the ground and in the air (spec § 3.5).
-- The loop follows Draconis `draconis:mount` (MIT), without HUD or breath.

local S = winged_horse.S
local speed = winged_horse.speed
local has_mcl_player = core.get_modpath("mcl_player") ~= nil

-- Seat on the back, in model units (scaled by the horse's visual size).
local SEAT = { x = 0, y = 1.55, z = -0.05 }

-- The rider's camera stays at the withers: raised to the rider's head.
-- Units of 1/10 node; Luanti caps third-person offsets at 15 up.
local EYE_FIRST, EYE_BACK, EYE_FRONT = { x = 0, y = 10, z = 0 }, { x = 0, y = 7, z = 0 }, { x = 0, y = 10, z = 0 }

-- Forward flight follows the look pitch beyond this angle (radians).
local PITCH_DEAD_ZONE = 0.15

function winged_horse.walkable(pos)
	local def = core.registered_nodes[core.get_node(pos).name]
	return def ~= nil and def.walkable
end

-- Feet at `pos` on firm ground, room for a body 2 nodes high.
function winged_horse.stands_at(pos)
	local walkable = winged_horse.walkable
	return walkable(vector.offset(pos, 0, -0.2, 0))
		and not walkable(vector.offset(pos, 0, 0.5, 0)) and not walkable(vector.offset(pos, 0, 1.5, 0))
end

-- Off the horse's collision box: left side, right side, behind, in front.
local function step_off_spot(pos, yaw)
	local fx, fz = -math.sin(yaw), math.cos(yaw)
	for _, o in ipairs({ { -fz, fx, 1.1 }, { fz, -fx, 1.1 }, { -fx, -fz, 1.6 }, { fx, fz, 1.6 } }) do
		local p = vector.new(pos.x + o[1] * o[3], pos.y, pos.z + o[2] * o[3])
		if winged_horse.stands_at(p) then return p end
	end
end

local function player_data(player)
	return has_mcl_player and mcl_player.players and mcl_player.players[player]
end

function winged_horse.mount(self, player)
	if self.rider or player:get_attach() then return false end
	self.rider = player
	player:set_attach(self.object, "", SEAT, { x = 0, y = 0, z = 0 })

	-- An attached object inherits its parent's scale.
	local k = 1 / winged_horse.visual_size
	player:set_properties({ visual_size = { x = k, y = k } })
	player:set_eye_offset(EYE_FIRST, EYE_BACK, EYE_FRONT)
	player:set_look_horizontal(self.object:get_yaw() or 0)
	local data = player_data(player)
	if data then

		-- Mineclonia animates attached players only through this flag.
		data.attached = true
		local name = player:get_player_name()
		core.after(0.2, function()
			local p = core.get_player_by_name(name)
			if p and p:get_attach() then
				mcl_player.player_set_animation(p, "sit_mount", 30)
			end
		end)
	end
	self:initiate_utility("winged_horse:mount", self)
	self:set_utility_score(1)
	return true
end

-- Detach the rider; the horse then waits where it stands.
function winged_horse.dismount(self)
	local player = self.rider
	self.rider = nil
	local pos = self.object:get_pos()
	if pos then
		self.anchor = self:memorize("anchor", pos)
	end
	if not player or not player:is_valid() then return end
	player:set_detach()

	-- Nowhere to step down: on the horse's back.
	if pos then
		player:set_pos(step_off_spot(pos, self.object:get_yaw() or 0) or vector.offset(pos, 0, 1.7, 0))
	end
	player:set_properties({ visual_size = { x = 1, y = 1 } })
	player:set_eye_offset()
	local data = player_data(player)
	if data then
		data.attached = false
		mcl_player.player_set_animation(player, "stand", 30)
	end
end

function winged_horse.try_mount(self, player)
	local name = player:get_player_name()
	if name ~= self.owner then
		core.chat_send_player(name, S("This winged horse belongs to @1.", self.owner or "?"))
		return false
	end
	return winged_horse.mount(self, player)
end

local function ground_step(s, ctrl, yaw)
	s:set_gravity(-9.8)
	if ctrl.jump then
		winged_horse.action_takeoff(s)
	elseif ctrl.up then
		s:set_forward_velocity(ctrl.aux1 and speed.gallop or speed.walk)
		s:turn_to(yaw, 4)
		s:animate(ctrl.aux1 and "run" or "walk")
	else
		s:animate("stand")
	end
end

-- Forward + backward cancel out in Luanti: diving is forward while looking down.
local function air_step(s, ctrl, player)
	local forward = ctrl.up and (ctrl.aux1 and speed.fly_fast or speed.fly) or 0
	local vy = 0
	if s._landing or ctrl.down then
		vy = -speed.climb
	elseif ctrl.jump then
		vy = speed.climb
	elseif forward > 0 then
		local pitch = player:get_look_vertical()
		if math.abs(pitch) > PITCH_DEAD_ZONE then
			vy = -forward * math.sin(pitch)
			forward = forward * math.cos(pitch)
		end
	end
	s:set_gravity(0)
	s:set_forward_velocity(forward)
	s:set_vertical_velocity(vy)
	winged_horse.tilt_to(s, player:get_look_horizontal(), 2)
	s:animate(ctrl.up and "fly" or "hover")
	if vy < 0 and (s.touching_ground or s.in_liquid) then
		winged_horse.action_land(s)
	end
end

creatura.register_utility("winged_horse:mount", function(self)
	self:halt()
	self._landing = false
	self:set_utility(function(s)
		local player = s.rider

		-- A rider who left the game was detached by the engine (or Mineclonia).
		if not player or not player:is_valid() or player:get_attach() ~= s.object then
			s.rider = nil
			return true
		end
		if s:get_action() then return end
		local ctrl = player:get_player_control()
		local yaw = player:get_look_horizontal()
		if s.is_landed then

			-- Sneak in the air lands first, then lets the rider off.
			if ctrl.sneak or s._landing then
				s._landing = false
				winged_horse.dismount(s)
				return true
			end
			ground_step(s, ctrl, yaw)
		else
			s._landing = s._landing or ctrl.sneak
			air_step(s, ctrl, player)
		end
	end)
end)
