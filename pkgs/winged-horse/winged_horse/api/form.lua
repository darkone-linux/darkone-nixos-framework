-- Owner menu (sneak + right-click): name, orders, back into the egg (spec § 3.7).

local S = winged_horse.S
local F = core.formspec_escape
local FORM, CONFIRM = "winged_horse:menu", "winged_horse:egg"
local MAX_NAME = 32

local LABELS = {
	stay = S("Stay"),
	follow = S("Follow me"),
	ground = S("Stay on the ground"),
	free = S("Do as you like"),
}

-- Horse whose menu each player has open.
local open = {}

function winged_horse.set_name(self, name)
	name = (name or ""):trim():sub(1, MAX_NAME)
	self.nametag = self:memorize("nametag", name)
	self.object:set_properties({ nametag = name, nametag_color = "#ffffff" })
end

function winged_horse.show_menu(self, player)
	local fs = {
		"formspec_version[6]size[8,8]",
		"label[0.5,0.6;", F(S("Winged horse")), "]",
		"field[0.5,1.5;5,0.8;name;", F(S("Name")), ";", F(self.nametag or ""), "]",
		"field_close_on_enter[name;false]",
		"button[5.7,1.5;1.8,0.8;rename;", F(S("Rename")), "]",
	}
	for i, order in ipairs(winged_horse.orders) do
		if order == self.order then
			table.insert(fs, "style[order_" .. order .. ";bgcolor=#4a8a3a]")
		end
		table.insert(fs, ("button[0.5,%g;7,0.8;order_%s;%s]"):format(1.8 + i, order, F(LABELS[order])))
	end
	table.insert(fs, "button[0.5,6.9;4.8,0.8;egg;" .. F(S("Back into the egg")) .. "]")
	table.insert(fs, "button_exit[5.7,6.9;1.8,0.8;close;" .. F(S("Close")) .. "]")
	local name = player:get_player_name()
	open[name] = self.object
	core.show_formspec(name, FORM, table.concat(fs))
end

local function show_confirm(name)
	core.show_formspec(name, CONFIRM, table.concat({
		"formspec_version[6]size[8,3.6]",
		"textarea[0.5,0.4;7,1.5;;;", F(S("Put this winged horse back into its egg? Its name and coat will be lost.")), "]",
		"button_exit[0.5,2.3;3.4,0.8;egg_yes;", F(S("Back into the egg")), "]",
		"button[4.1,2.3;3.4,0.8;egg_no;", F(S("Cancel")), "]",
	}))
end

-- Public for the tests.
function winged_horse.receive_fields(player, formname, fields)
	if formname ~= FORM and formname ~= CONFIRM then return end
	local name = player:get_player_name()
	local obj = open[name]
	local self = obj and obj:get_luaentity()

	-- `egg_yes` closes the form: checked before `quit`.
	if fields.egg_yes and self and self.owner == name then
		open[name] = nil
		winged_horse.to_egg(self, player)
		return true
	end
	if fields.quit or not self or self.owner ~= name then
		open[name] = nil
		return true
	end
	if fields.egg then
		show_confirm(name)
	elseif fields.egg_no then
		winged_horse.show_menu(self, player)
	end
	if fields.rename or fields.key_enter_field == "name" then
		winged_horse.set_name(self, fields.name)
	end
	for _, order in ipairs(winged_horse.orders) do
		if fields["order_" .. order] then
			winged_horse.set_order(self, order)
			winged_horse.show_menu(self, player)
		end
	end
	return true
end

core.register_on_player_receive_fields(winged_horse.receive_fields)

core.register_on_leaveplayer(function(player)
	open[player:get_player_name()] = nil
end)
