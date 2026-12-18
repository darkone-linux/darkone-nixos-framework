-- Coats and markings, drawn when the egg is placed (spec § 3.11).

-- Grey-scale layers of the model, tinted with `^[multiply`.
local REALISTIC = {
	white = { body = "#ffffff", mane = "#ffffff" },
	grey = { body = "#9a9a9a", mane = "#4a4a4a" },
	dun = { body = "#d9bc80", mane = "#2e2620" },
	palomino = { body = "#dca852", mane = "#f7efdc" },
	chestnut = { body = "#a8582e", mane = "#84401e" },
	bay = { body = "#7d4b27", mane = "#2a221c" },
	dark_bay = { body = "#4f3322", mane = "#241c16" },
	black = { body = "#33302e", mane = "#2a2725" },
}

-- Fairy-tale coats, 1 in 30 each.
local TALE = {
	silver = { body = "#d4dce8", mane = "#f4f8ff" },
	gold = { body = "#ffc928", mane = "#fff0a0" },
	midnight = { body = "#3a55a0", mane = "#dfe6ff" },
}
local TALE_ODDS = 30
local WING_LIGHTEN = 0.3

winged_horse.coats = {}
local realistic, tale = {}, {}
for id, c in pairs(REALISTIC) do
	winged_horse.coats[id] = c
	table.insert(realistic, id)
end
for id, c in pairs(TALE) do
	winged_horse.coats[id] = c
	table.insert(tale, id)
end

-- Fixed order: the same random draw gives the same coat on every server.
table.sort(realistic)
table.sort(tale)

winged_horse.markings = { "none", "socks", "spots", "dapples" }

-- `rand(n)` returns 1..n; math.random by default.
function winged_horse.draw_coat(rand)
	rand = rand or math.random
	local r = rand(TALE_ODDS)
	if r <= #tale then
		return tale[r]
	end
	return realistic[rand(#realistic)]
end

function winged_horse.draw_marking(rand)
	rand = rand or math.random
	return winged_horse.markings[rand(#winged_horse.markings)]
end

local function lighten(hex, k)
	local out = "#"
	for i = 2, 6, 2 do
		local c = tonumber(hex:sub(i, i + 1), 16)
		out = out .. string.format("%02x", math.floor(c + (255 - c) * k + 0.5))
	end
	return out
end

-- Texture string of a coat and a marking.
function winged_horse.texture(coat_id, marking)
	local coat = winged_horse.coats[coat_id] or REALISTIC.bay
	local tex = "winged_horse_coat.png^[multiply:" .. coat.body
		.. "^(winged_horse_wings.png^[multiply:" .. lighten(coat.body, WING_LIGHTEN) .. ")"
		.. "^(winged_horse_mane.png^[multiply:" .. coat.mane .. ")"
	if marking and marking ~= "none" then
		tex = tex .. "^winged_horse_" .. marking .. ".png"
	end
	return tex .. "^winged_horse_details.png"
end
