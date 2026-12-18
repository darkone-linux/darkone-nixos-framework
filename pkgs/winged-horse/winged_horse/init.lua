-- Winged horse: a creatura mob to ride on the ground and in the air.
-- Spec: DNF `.specs/dnf/luanti-cheval-aile.md`.

winged_horse = {
	S = core.get_translator("winged_horse"),

	-- 85 % of the pegasus model, whose unit is one node at visual size 10.
	visual_size = 8.5,

	-- Nodes per second; to be tuned in game.
	speed = { walk = 4.5, gallop = 10, fly = 12, fly_fast = 20, climb = 8 },

	-- Speed at which a gait animation plays at its nominal rate: legs follow
	-- the actual speed (stride of the model's walk and run cycles).
	gait_speed = { walk = 2.6, run = 5 },

	-- Wandering radius around the anchor, per order (spec § 3.6).
	radius = { ground = 16, free = 32 },

	-- Ranges in seconds (glTF), speed 1 = real time. The ground gaits are the
	-- pegasus frames / 60, played at its own frame rates.
	animations = {
		stand = { range = { x = 1 / 60, y = 59 / 60 }, speed = 10 / 60, frame_blend = 0.3, loop = true },
		walk = { range = { x = 70 / 60, y = 89 / 60 }, speed = 26 / 60, frame_blend = 0.3, loop = true },
		run = { range = { x = 101 / 60, y = 119 / 60 }, speed = 40 / 60, frame_blend = 0.3, loop = true },
		takeoff = { range = { x = 4.25, y = 5.25 }, speed = 1, frame_blend = 0.2, loop = false },
		hover = { range = { x = 5.5, y = 6.5 }, speed = 1, frame_blend = 0.3, loop = true },
		fly = { range = { x = 7, y = 7.75 }, speed = 1, frame_blend = 0.3, loop = true },
		land = { range = { x = 8, y = 8.75 }, speed = 1, frame_blend = 0.2, loop = false },
		glide = { range = { x = 9, y = 11 }, speed = 1, frame_blend = 0.5, loop = true },
	},
}

local path = core.get_modpath("winged_horse")
for _, file in ipairs({ "coat", "flight", "mount", "behaviors", "form", "entity" }) do
	dofile(path .. "/api/" .. file .. ".lua")
end

if core.get_modpath("mtt") and mtt.enabled then
	dofile(path .. "/tests.lua")
end
