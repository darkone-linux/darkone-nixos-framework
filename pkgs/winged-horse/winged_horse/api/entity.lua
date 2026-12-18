-- The winged horse entity and its egg (spec § 3.2, § 3.3, § 3.12).

local S = winged_horse.S
local EGG = "winged_horse:egg"
local vs = winged_horse.visual_size

-- Played by name; silent when the mod shipping them is absent.
local NEIGH = core.get_modpath("mobs_mc") and "mobs_mc_horse_random"
local FLAP = core.get_modpath("draconis") and "draconis_flap"
local FLAP_PERIOD = { fly = 0.75, hover = 1.0, takeoff = 1.0 }

local function on_activate(self)
	self.owner = self:recall("owner")
	self.anchor = self:recall("anchor")
	self.order = self:recall("order") or winged_horse.default_order
	self.is_landed = self:recall("is_landed") ~= false
	self.coat = self:recall("coat") or self:memorize("coat", winged_horse.draw_coat())
	self.marking = self:recall("marking") or self:memorize("marking", winged_horse.draw_marking())
	self.object:set_properties({ textures = { winged_horse.texture(self.coat, self.marking) } })
	winged_horse.set_name(self, self:recall("nametag"))

	-- Reloaded in the air (server restart): hold position until it lands.
	if not self.is_landed then
		self:set_gravity(0)
	end
end

local function play(self, sound, gain)
	core.sound_play(sound, { object = self.object, gain = gain, max_hear_distance = 24 }, true)
end

local function sounds(self, dtime)
	local period = FLAP_PERIOD[self._anim]
	if FLAP and period then
		self._flap = (self._flap or 0) - dtime
		if self._flap <= 0 then
			self._flap = period
			play(self, FLAP, 0.5)
		end
	elseif NEIGH and self.is_landed and self:timer(1) and math.random(40) == 1 then
		play(self, NEIGH, 0.6)
	end
end

-- Walk and run cycles sped up or slowed down to the horizontal speed.
local function gait(self)
	local ref = winged_horse.gait_speed[self._anim]
	local vel = self.object:get_velocity()
	if not ref or not vel then
		self._gait_anim = nil
		return
	end
	local k = math.max(0.75, math.min(2, math.sqrt(vel.x ^ 2 + vel.z ^ 2) / ref))
	local fps = self.animations[self._anim].speed * k

	-- `animate` resets the rate when the animation changes.
	if self._gait_anim ~= self._anim or math.abs(fps - self._gait_fps) > 0.05 * fps then
		self._gait_anim, self._gait_fps = self._anim, fps
		self.object:set_animation_frame_speed(fps)
	end
end

local function give_egg(player)
	local inv = player:get_inventory()
	local egg = ItemStack(EGG)
	if core.is_creative_enabled(player:get_player_name()) and inv:contains_item("main", egg) then
		return
	end
	local left = inv:add_item("main", egg)
	if not left:is_empty() then
		core.add_item(player:get_pos(), left)
	end
end

-- Invulnerable: the punch is consumed. Sneak + punch by its owner turns it
-- back into an egg.
local function on_punch(self, puncher)
	if not puncher or not puncher:is_player() or self.rider then return true end
	if puncher:get_player_name() == self.owner and puncher:get_player_control().sneak then
		give_egg(puncher)
		self.object:remove()
	end
	return true
end

local function on_rightclick(self, clicker)
	if not clicker or not clicker:is_player() or self.rider then return end
	local name = clicker:get_player_name()
	if name ~= self.owner then
		winged_horse.try_mount(self, clicker)
		return
	end
	local item = clicker:get_wielded_item()
	if item:get_name() == "mcl_mobitems:nametag" then
		local tag = item:get_meta():get_string("name")
		if tag ~= "" then
			winged_horse.set_name(self, tag)
			if not core.is_creative_enabled(name) then
				item:take_item()
				clicker:set_wielded_item(item)
			end
		end
	elseif clicker:get_player_control().sneak then
		winged_horse.show_menu(self, clicker)
	else
		winged_horse.try_mount(self, clicker)
	end
end

creatura.register_mob("winged_horse:horse", {
	description = S("Winged horse"),
	visual_size = { x = vs, y = vs },
	mesh = "winged_horse.glb",
	textures = { "winged_horse_coat.png" },
	makes_footstep_sound = true,
	stepheight = 1.1,

	max_health = 40,
	protected = true,
	_vitals = function() end,   -- no fall, fire, drowning or crowding damage
	max_fall = 0,
	despawn_after = false,

	speed = winged_horse.speed.walk,
	turn_rate = 6,
	hitbox = { width = 0.55, height = 1.65 },
	animations = winged_horse.animations,
	utility_stack = winged_horse.utility_stack,

	activate_func = on_activate,
	step_func = function(self, dtime)
		sounds(self, dtime)
		gait(self)
	end,
	deactivate_func = function(self)
		if self.rider then winged_horse.dismount(self) end
	end,
	on_punch = on_punch,
	on_rightclick = on_rightclick,
})

creatura.register_spawn_item("winged_horse:horse", {
	itemstring = EGG,
	description = S("Winged horse"),
	inventory_image = "winged_horse_egg.png",
	groups = { spawn_egg = 1 },
	on_spawn = function(self, player)
		self.owner = self:memorize("owner", player:get_player_name())
		self.anchor = self:memorize("anchor", self.object:get_pos())
	end,
})
