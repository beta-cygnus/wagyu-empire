--!strict
-- Names (G1): the curated list cows are named from. No free text is ever shown to other players
-- (GAME_FRAME §10); a cow's name is re-rolled from this list with Herd.RerollName.
-- Friendly, all-ages pet names: Japanese countryside words, sweets and plants, plus cosy farm names.

export type NameEntry = { id: string, name: string }

local RAW = {
	-- sweets and snacks
	"Mochi", "Kinako", "Azuki", "Daifuku", "Dango", "Taiyaki", "Dorayaki", "Senbei", "Manju", "Yokan",
	"Warabi", "Amanatto", "Purin", "Castella", "Karinto", "Ohagi", "Sakuramochi", "Kashiwa", "Zenzai",
	"Shiratama", "Kibi", "Ramune", "Monaka", "Konpeito", "Imagawa",
	-- kitchen and garden
	"Onigiri", "Nori", "Miso", "Shiso", "Wasabi", "Sansho", "Matcha", "Hojicha", "Genmai", "Sencha",
	"Kabocha", "Satsuma", "Kuri", "Kaki", "Nashi", "Ringo", "Mikan", "Biwa", "Suika", "Ichigo", "Budou",
	"Komugi", "Mugi", "Soba", "Udon", "Somen", "Tamago", "Tofu", "Natto", "Konbu", "Shiitake", "Maitake",
	"Enoki", "Nameko", "Daikon", "Ninjin", "Negi", "Gobo", "Renkon", "Satoimo", "Edamame", "Kinpira",
	"Okara", "Yuba", "Mitsuba", "Yuzu", "Ume",
	-- flowers, sky and seasons
	"Hanako", "Momo", "Sakura", "Sumire", "Kiku", "Tsubaki", "Kaede", "Hinata", "Kohaku", "Momiji",
	"Hotaru", "Tanpopo", "Nanohana", "Ajisai", "Hasu", "Botan", "Fuji", "Asagao", "Himawari", "Yuki",
	"Kumo", "Sora", "Kaze", "Niji", "Hoshi", "Tsuki", "Hikari", "Asahi", "Koharu", "Natsu", "Aki",
	"Fuyu", "Haru", "Kogane", "Shiro", "Kuro", "Akane", "Ruri", "Hisui", "Sango", "Shinju", "Kinu",
	"Wata", "Fuwa", "Mofu", "Poko", "Pon", "Maru", "Chibi",
	-- folk-tale friends
	"Taro", "Jiro", "Saburo", "Goro", "Kintaro", "Momotaro", "Tanuki", "Kitsune", "Usagi", "Risu",
	"Suzume", "Tsubame", "Kame", "Koi", "Medaka", "Tombo", "Bunbuku",
	-- cosy farm names
	"Biscuit", "Pudding", "Toffee", "Caramel", "Butterscotch", "Hazel", "Clover", "Bramble", "Maple",
	"Juniper", "Willow", "Pebble", "Button", "Truffle", "Nutmeg", "Ginger", "Pepper", "Cinnamon",
	"Waffles", "Pancake", "Muffin", "Dumpling", "Noodle", "Bean", "Sprout", "Acorn", "Chestnut",
	"Clementine", "Marigold", "Daisy", "Poppy", "Buttercup", "Thistle", "Fern", "Moss", "Basil", "Sage",
	"Rosemary", "Thyme", "Saffron", "Honey", "Cocoa", "Fudge", "Marshmallow", "Sundae", "Brownie",
	"Cupcake", "Pretzel", "Crumpet", "Scone", "Tumbleweed", "Dewdrop", "Starlight", "Moonbeam", "Sunny",
	"Breezy", "Misty", "Rosie", "Penny", "Dottie", "Winnie", "Bessie", "Clarabelle", "Doodle", "Ziggy",
	"Pippin", "Bonbon", "Gumdrop", "Jellybean", "Lollipop",
}

local Names = {}

Names.list = {} :: { NameEntry }
Names.byId = {} :: { [string]: NameEntry }

for _, name in RAW do
	local id = string.lower(name)
	if Names.byId[id] == nil then
		local entry = { id = id, name = name }
		table.insert(Names.list, entry)
		Names.byId[id] = entry
	end
end

Names.FALLBACK = "Mochi"

return Names
