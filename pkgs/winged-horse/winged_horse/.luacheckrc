std = "luajit"
max_line_length = 120

globals = { "winged_horse" }

read_globals = {
	"core", "vector", "ItemStack",
	table = { fields = { "copy" } },
	string = { fields = { "trim" } },
	"creatura", "mcl_player", "mtt",
}
