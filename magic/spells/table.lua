-- Magic System Rework 2.0 by amakri, original Magic System by Dalas
local _ = wesnoth.textdomain "wesnoth-ctl"

--###########################################################################################################################################################
--                                                                  DEFINE SKILLS
--###########################################################################################################################################################
-- Description style (kept in step with TDG's skill_set.lua):
--   * the "Attack:/Spell:/Passive:/Radius:" heading comes from a header_*()
--     helper, so its markup lives in ONE place and translators see the word
--     alone instead of a copy of the markup in all 49 descriptions;
--   * emphasis inside a <span> is written as attributes (style='italic'
--     weight='bold'), not as nested <i>/<b> tags -- the descriptions are drawn
--     by a rich_label, which maps a span's attributes onto the text it wraps
--     and does not recurse into tags nested inside it;
--   * game terms link into the help browser with <ref dst='...'>;
--   * costs are written "8 XP", uppercase and spaced.
function label(text)      return "<span size='1000'> \n</span><span size='large'>"..text.."</span><span size='8000'>\n </span>"  end
function header_attack()  return "<span color='#ad6a61' style='italic' weight='bold'>".._"Attack:" .." </span>"  end
function header_spell()   return "<span color='#6ca364' style='italic' weight='bold'>".._"Spell:"  .." </span>"  end
function header_passive() return "<span color='#a9a150' style='italic' weight='bold'>".._"Passive:".." </span>"  end
function header_radius()  return "<span color='#ad6a61' style='italic' weight='bold'>".._"Radius:" .." </span>"  end

local skill_set = {
	-------------------------
	-- MAGIC BLAST
	-------------------------
	[1] = {
		id          = "skill_magic_blast",
		label       = label(_"Magic Blast"),
		image       = "attacks/mud-missile.png",
		description = header_attack().._"Ranged 9x2 impact, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
		description_by_level = {
			[1] = header_attack().._"Ranged 9x2 impact, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[2] = header_attack().._"Ranged 12x3 impact, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[3] = header_attack().._"Ranged 12x3 impact, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[4] = header_attack().._"Ranged 12x3 impact, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
		},
	},
	-------------------------
	-- SUMMON
	-------------------------
	[2] = {
		id          = "skill_summon",
		label       = label(_"Summon"),
		image       = "icons/summon.png",
		-- #po: Закличте духа природи до себе на допомогу, навіть знаходячись за межами цитаделі.    Для цього закляття використовується <span color='#FFD700' style='italic'>золото</span> та <span color='#00bbe6' style='italic'>досвід</span>
		description = header_spell().._"Summon the spirit of nature to your aid, even when outside the keep.\n           This spell uses <span color='#FFD700' style='italic'>gold</span> and <span color='#00bbe6' style='italic'>experience</span>.",
		description_extra_separator = ", ",
		description_extra = {
			skill_summon_water = _"           <i><ref dst='unit_Elemental Water'>Water Elemental</ref></i>",
			skill_summon_air   = _"           <i><ref dst='unit_Elemental Air'>Air Elemental</ref></i>",
			skill_summon_fire  = _"           <i><ref dst='unit_Elemental Fire'>Fire Elemental</ref></i>",
		},
		subskills   = {
			[1]={ id="skill_summon_water",   xp_cost=8,  gold_cost=10, label="   <span>".._"Water".." (<span color='#FFD700' style='italic'>".._"10G".."</span> <span color='#00bbe6' style='italic'>".._"8 XP".."</span>)</span>   " },
			[2]={ id="skill_summon_air",     xp_cost=8,  gold_cost=10, label="   <span>".._"Air"  .." (<span color='#FFD700' style='italic'>".._"10G".."</span> <span color='#00bbe6' style='italic'>".._"8 XP".."</span>)</span>   " },
			[3]={ id="skill_summon_fire",   xp_cost=8,  gold_cost=12, label="   <span>".._"Fire" .." (<span color='#FFD700' style='italic'>".._"12G".."</span> <span color='#00bbe6' style='italic'>".._"8 XP".."</span>)</span>   " }, },
	},
	-------------------------
	-- SHIELD
	-------------------------
	[3] = {
		id          = "skill_shield",
		label       = label(_"Shield"),
		image       = "icons/shield.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to gain <i>+20% dodge chance</i> until the start of your next turn or until cancelled.",
		xp_cost=8,
	},
 	-------------------------
 	-- STASIS
 	-------------------------
 	[4] = {
 		id          = "skill_stasis",
 		label       = label(_"Stasis"),
 		image       = "icons/stasis.png",
 		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> and <span color='#c06a61' style='italic'>your attack</span> to <i><ref dst='weaponspecial_petrifies'>petrify</ref></i> yourself and adjacent units\n           until the start of your next turn.",
 		xp_cost=12,
 	},
	-------------------------
	-- PANACEA
	-------------------------
	[5] = {
		id          = "skill_panacea",
		label       = label(_"Panacea"),
		image       = "icons/potion_green_small.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to fully heal the lowest-health adjacent ally, and increase\n           its attacks, strikes, and damage by its level. <span color='#bb0000' weight='bold'>Next turn, it dies.</span>",
		xp_cost=12,
	},
	-------------------------
	-- CHILL TOUCH
	-------------------------
	[6] = {
		id          = "skill_chill_touch",
		label       = label(_"Chill Touch"),
		image       = "icons/chill-touch.png",
		description = header_attack().._"Melee 6x3 cold, <i><ref dst='weaponspecial_slows'>slows</ref></i>.",
	},
	-------------------------
	-- LEVITATE
	-------------------------
	[7] = {
		id          = "skill_levitate",
		label_by_level = {
			[1] = label(_"Levitate"),
			[3] = label(_"Flight"),
		},
		image_by_level = {
			[1] = "icons/levitate.png",
			[3] = "icons/sandals.png",
		},
		description_by_level = {
			[1] = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to gain the <i><ref dst='ability_skirmisher'>skirmisher</ref></i> ability and <i>50%</i> defense on all terrain.\n           Lasts until the start of your next turn or until cancelled.",
			[3] = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to gain the <i><ref dst='ability_skirmisher'>skirmisher</ref></i> ability, <i>50%</i> defense on all terrain and <i>+2 MP</i>.\n           Lasts until the start of your next turn or until cancelled.",
		},
		xp_cost=8,
	},
	-------------------------
	-- MNEMONIC
	-------------------------
	[8] = {
		id          = "skill_mnemonic",
		label       = label(_"Mnemonic"),
		image       = "icons/mnemonic.png",
		description = header_passive().._"Whenever an adjacent ally gains XP, you gain the same amount of XP.",
	},
	-------------------------
	-- FIND FAMILIAR
	-------------------------
	[9] = {
		id          = "skill_find_familiar",
		label       = label(_"Find Familiar"),
		image       = "icons/find-familiar.png",
		description = header_passive().._"Begin each scenario with your trusty pet <i><ref dst='unit_Raven'>raven</ref></i>.\n               Your familiar’s level and XP persist across scenarios, but reset if it dies.",
	},
	-------------------------
	-- FIREBALL2
	-------------------------
	[10] = {
		id          = "skill_fireball2",
		label       = label(_"Fireball"),
		image       = "attacks/fireball.png",
		description = header_attack().._"Ranged 8x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
		description_by_level = {
			[1] = header_attack().._"Ranged 6x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[2] = header_attack().._"Ranged 8x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[3] = header_attack().._"Ranged 12x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[4] = header_attack().._"Ranged 12x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
		},
	},
	-------------------------
	-- GLAMOUR
	-------------------------
	[11] = {
		id          = "skill_glamour",
		label       = label(_"Glamour"),
		image       = "icons/glamour.png",
		description = header_passive().._"Gain the <i><ref dst='ability_leadership'>leadership</ref></i> ability.",
	},
	-------------------------
	-- ENERVATE
	-------------------------
	[12] = {
		id          = "skill_enervate",
		label       = label(_"Siphon"),
		image       = "icons/enervate.png", -- better than fireball2 vs orcs or undead, but sarians resist arcane and are vulnerable to fire. You also get this a few scenarios later than fireball2.
		description = header_attack().._"Ranged 8x4 arcane, <i><ref dst='weaponspecial_magical'>magical</ref></i>, <i><ref dst='weaponspecial_drains'>drains</ref></i>.",
	},
	-------------------------
	-- BLIZZARD
	-------------------------
	[13] = {
		id          = "skill_blizzard",
		label       = label(_"Blizzard"),
		image       = "icons/blizzard.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>16 XP</span> and <span color='#c06a61' style='italic'>your attack</span> to <i><ref dst='weaponspecial_slows'>slow</ref></i> enemy units and freeze terrain in a 3-hex radius.",
		xp_cost=16, atk_cost=1,
	},
	-------------------------
	-- COUNTERSPELL
	-------------------------
	[14] = {
		id          = "skill_counterspell",
		label       = label(_"Counterspell"),
		image       = "icons/counterspell.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>16 XP</span> to <i>disallow <ref dst='weaponspecial_magical'>magical</ref> attacks</i> in a 3-hex radius, until cancelled.\n           Prevents spellcasting, but not passive skills.",
		xp_cost=16,
	},
	-------------------------
	-- DANCING DAGGERS
	-------------------------
	[15] = {
		id          = "skill_dancing_daggers",
		label       = label(_"Dancing Daggers"),
		image       = "icons/dancing-daggers.png",
		description = header_attack().._"Ranged 5x8 blade, <i><ref dst='weaponspecial_backstab'>backstab</ref></i>.",
	},
	-------------------------
	-- CONTINGENCY
	-------------------------
	[16] = {
		id          = "skill_contingency",
		label       = label(_"Contingency"),
		image       = "icons/contingency.png",
		description = header_passive().._"Whenever one of your soldiers dies, they are instead safely returned to your recall list.",
	},
	-------------------------
	-- LIGHTNING
	-------------------------
	[17] = {
		id          = "skill_lightning",
		label       = label(_"Chain Lightning"),
		image       = "attacks/lightning.png",
		description = header_attack().._"Ranged 9x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>. If this attack kills an enemy, you may attack again.",
		description_by_level = {
			[1] = header_attack().._"Ranged 5x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>. If this attack kills an enemy, you may attack again.",
			[3] = header_attack().._"Ranged 9x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>. If this attack kills an enemy, you may attack again.",
			[4] = header_attack().._"Ranged 14x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>. If this attack kills an enemy, you may attack again.",
		},
	},
	-------------------------
	-- TIME DILATION
	-------------------------
	[18] = {
		id          = "skill_time_dilation",
		label       = label(_"Time Dilation"),
		image       = "icons/time-dilation.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>48 XP</span> to grant yourself and all allies double <ref dst='movement'>movement</ref> and a second attack this turn.\n           When this turn ends, affected units become <i><ref dst='weaponspecial_slows'>slowed</ref></i>.",
		xp_cost=48,
	},
	-------------------------
	-- CATACLYSM
	-------------------------
	[19] = {
		id          = "skill_cataclysm",
		label       = label(_"Cataclysm"),
		image       = "icons/cataclysm.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>99 XP</span> and <span color='#c06a61' style='italic'>your attack</span> to injure everyone in a 4-hex radius for 40%-90%\n           of their current HP. Melts snow, burns forest, and levels castles/villages.",
		xp_cost=99, atk_cost=1,
	},
	-------------------------
	-- MAGIC MISSILE
	-------------------------
	[20] = {
		id          = "skill_magic_missile",
		label       = label(_"Magic Missile"),
		image       = "attacks/magic-missile.png",
		description = header_attack().._"Ranged 10x3 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
		description_by_level = {
			[1] = header_attack().._"Ranged 7x3 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[2] = header_attack().._"Ranged 10x3 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[3] = header_attack().._"Ranged 10x3 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
			[4] = header_attack().._"Ranged 10x3 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
		},
	},
	-------------------------
	-- DISTANT ATTACK
	-------------------------
	[21] = {
		id          = "skill_disattack",
		label       = label(_"Ray of Light"),
		image       = "attacks/beam-eye.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>6 XP</span>, щоб атакувати ворога дальньою містичною атакою <b>9x3</b>. \n<i>6 клітинок.</i>
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>6 XP</span> to attack the enemy with a <b>9x3</b> ranged arcane attack. \n"..header_radius().._"<i>6 hexes.</i>",
		xp_cost=6,
	},
	-------------------------
	-- SWAP
	-------------------------
	[22] = {
		id          = "skill_swap",
		label       = label(_"Swap"),
		image       = "icons/swap.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>8 XP</span>, щоб миттєво обмінятися місцями з будь-яким юнітом. \n<i>4 клітинки.</i>
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to instantly swap places with any unit. \n"..header_radius().._"<i>4 hexes.</i>",
		xp_cost=8,
	},
	-------------------------
	-- DISTANT HEAL
	-------------------------
	[23] = {
		id          = "skill_disheal",
		label       = label(_"Distant Heal"),
		image       = "icons/disheal.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>6 XP</span>, щоб вилікувати себе або дружнього юніта на +8 ОЗ. \n<i>7 клітинок.</i>
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>6 XP</span> to <ref dst='ability_cures'>cure</ref> yourself or a friendly unit and heal for +8 HP. \n"..header_radius().._"<i>7 hexes.</i>",
		xp_cost=6,
	},
	-------------------------
	-- WARD
	-------------------------
	[24] = {
		id          = "skill_ward",
		label       = label(_"Holy Ward"),
		image       = "icons/ward.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>10 XP</span>, щоб розмістити на мапі <i><ref dst='unit_Brazier'>Оберіг</ref></i> із <b>60</b> ОЗ, що <i><ref dst='ability_deteriorate'>руйнується</ref></i> на <b>10</b> ОЗ щоходу.\n           Кожного ходу він завдаватиме навколишнім мерцям <b>20</b> містичної шкоди. \n<i>2 клітинки.</i>
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>10 XP</span> to place a <i><ref dst='unit_Brazier'>Ward</ref></i> with <b>60</b> HP that <i><ref dst='ability_deteriorate'>deteriorates</ref></i> by <b>10</b> HP each turn.\n           Each turn, it will deal <b>20</b> arcane damage to the surrounding undead. \n"..header_radius().._"<i>2 hexes.</i>",
		xp_cost=10,
	},
	-------------------------
	-- ILLUMINATE
	-------------------------
	[25] = {
		id          = "skill_illuminate",
		label       = label(_"Illuminate"),
		image       = "icons/illuminate.png",
		description = header_passive().._"Gain the <i><ref dst='ability_illumination'>illuminates</ref></i> ability.",
	},
	-------------------------
	-- LIGHTBEAM
	-------------------------
	[26] = {
		id          = "skill_lightbeam",
		label       = label(_"Lightbeam"),
		image       = "attacks/lightbeam.png",
		description = header_attack().._"Ranged 12x3 arcane, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
	},
	-------------------------
	-- MASSHEAL
	-------------------------
	[27] = {
		id          = "skill_massheal",
		label       = label(_"Massive Heal"),
		image       = "icons/massheal.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to heal every adjacent friendly unit for +10 HP.",
		xp_cost=12,
	},
	-------------------------
	-- SMITE
	-------------------------
	[28] = {
		id          = "skill_smite",
		label       = label(_"Smite"),
		image       = "attacks/banishment.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>16 XP</span> to deal 30 arcane damage to every adjacent enemy unit.",
		xp_cost=16,
	},
	-------------------------
	-- RAGE
	-------------------------
	[29] = {
		id          = "skill_fury",
		label       = label(_"Magic Rage"),
		image       = "attacks/frenzy.png",
		-- #po: Ваша власна атака ближнього бою стає <i>вогняною</i> та отримує <i>берсерк</i>.
		description = header_passive().._"Your own melee attack deals <i>fire</i> damage and gains <i><ref dst='weaponspecial_berserk'>berserk</ref></i>.",
	},
	-------------------------
	-- ASTRAL ARMS
	-------------------------
	[30] = {
		id          = "skill_astral_arms",
		label       = label(_"Weapon"),
		image       = "icons/sword-astral.png",
		description = header_spell().._"Change your melee weapon. Uses your spell for this turn.\n           Blade 8x4 astral <i><ref dst='weaponspecial_magical'>magical</ref></i>, Spear 18x2 <i><ref dst='weaponspecial_firststrike'>firststrike</ref></i>, Mace 12x2 <i><ref dst='weaponspecial_slows'>slows</ref></i>, Daggers 4x6 <i><ref dst='weaponspecial_backstab'>backstab</ref></i>.",
		subskills   = {
			[1]={ id="skill_arms_blade",   castable = true, label="   <span>".._"Blade"  .."</span>   "},
			[2]={ id="skill_arms_spear",   castable = true, label="   <span>".._"Spear"  .."</span>   "},
			[3]={ id="skill_arms_mace",    castable = true, label="   <span>".._"Mace"   .."</span>   "},
			[4]={ id="skill_arms_daggers", castable = true, label="   <span>".._"Daggers".."</span>   "},
		},
	},
	-------------------------
	-- PHANTOM FLURRY
	-------------------------
	[31] = {
		id          = "skill_phantom_flurry",
		label       = label(_"Flurry"), --TODO
		image       = "icons/boots_elven.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to double your attacks and movement points this turn.",
		xp_cost     = 12,
	},
	-------------------------
	-- PHYLACTERY
	-------------------------
	[32] = {
		id          = "skill_phylactery",
		label       = label(_"Phylactery"),
		image       = "icons/jewelry_necklace_amber.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>48 XP</span> to plant a skull on a chosen adjacent hex.\n           If you die while it stands, you revive on its hex with <i>50% HP</i>.",
		xp_cost     = 48,
	},
	-------------------------
	-- EMPATHY
	-------------------------
	[33] = {
		id          = "skill_empathy",
		label       = label(_"Empathy"),
		image       = "icons/potion_red_small.png",
		description = header_passive().._"Whenever an adjacent ally regains hitpoints, you gain <span color='#00bbe6' style='italic'>XP equal to half that amount</span>.",
	},
	-------------------------
	-- DISPEL
	-------------------------
	[34] = {
		id          = "skill_dispel",
		label       = label(_"Purge"),
		image       = "attacks/eyeofstorm.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>14 XP</span> to deal an <b>adjacent</b> <ref dst='..race_undead'>undead</ref> or <ref dst='..race_monster'>monster</ref> half the damage it has already taken.",
		xp_cost=14,
	},
	-------------------------
	-- FIREFLY
	-------------------------
	[35] = {
		id          = "skill_firefly",
		label       = label(_"Firefly"),
		image       = "icons/firefly.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>12 XP</span>, щоб випустити <i>Світлячка</i>, яким ви керуєте. Він літає, має <b>8</b> ОР, <b>1</b> ОЗ і не атакує.\n           Скасуйте закляття, щоб з’явитися на його місці, якщо там можна стояти.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to release a <i><ref dst='unit_Firefly'>Firefly</ref></i> you control. It flies, has <b>8</b> MP, <b>1</b> HP and no attack.\n           Cancel the spell to appear in its place, if you can stand there.",
		xp_cost     = 12,
	},
	-------------------------
	-- GLYPH
	-------------------------
	[36] = {
		id          = "skill_glyph",
		label       = label(_"Glyph"),
		image       = "attacks/rune.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>6 XP</span> to set a trap on an empty adjacent hex.\n           The first unit to step on it stops there and takes <i>12 arcane</i> damage.",
		xp_cost=6,
	},
	-------------------------
	-- ALIEN BONES
	-------------------------
	[37] = {
		id          = "skill_alien_bones",
		label       = label(_"Alien Bones"),
		image       = "icons/locked.png",
		description = header_passive().._"Whenever an allied undead dies within <i>3</i> hexes of you,\n           you heal <i>8 HP per its level</i>.",
	},
	-------------------------
	-- MATTER EXCHANGE
	-------------------------
	[38] = {
		id          = "skill_matter_exchange",
		label       = label(_"Matter Exchange"),
		image       = "icons/locked.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>28 XP</span> to trade your current hitpoints with a unit up to <i>5</i> hexes away.\n           Neither side may exceed its own maximum.",
		xp_cost=28,
	},
	-------------------------
	-- DECAY
	-------------------------
	[39] = {
		id          = "skill_decay",
		label       = label(_"Decay"),
		image       = "icons/locked.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>22 XP</span> to rot everything within <i>2</i> hexes: enemies take <i>24 impact</i>.",
		xp_cost=22,
	},
	-------------------------
	-- REFORGE
	-------------------------
	[40] = {
		id          = "skill_reforge",
		label       = label(_"Reforge"),
		image       = "icons/locked.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>20 XP</span> to remake an adjacent ally into the next level of its type.",
		xp_cost=20,
	},
	-------------------------
	-- EFFIGY
	-------------------------
	[41] = {
		id          = "skill_effigy",
		label       = label(_"Effigy"),
		image       = "icons/locked.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>26 XP</span> to remake an adjacent undead of <i>level 2 or lower</i>\n           into a lesser copy of yourself.",
		xp_cost=26,
	},
	-------------------------
	-- BONEMAIL
	-------------------------
	[42] = {
		id          = "skill_bonemail",
		label       = label(_"Bonemail"),
		image       = "icons/cuirass_muscled.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to take on a skeleton's resistances: <i>40% blade</i>, <i>60% pierce</i>, <i>60% cold</i>.\n           But <i>-20% impact</i>, <i>-20% fire</i> and <i>-40% arcane</i>. Lasts until cancelled.",
		xp_cost=12,
	},
	-------------------------
	-- REDEMPTION
	-------------------------
	[43] = {
		id          = "skill_redemption",
		label       = label(_"Redemption"),
		image       = "icons/sap.png",
		description = header_attack().._"Melee 7x3 arcane, <i><ref dst='weaponspecial_magical'>magical</ref></i>, <i><ref dst='weaponspecial_redemption'>redemption</ref></i>.",
	},
	-------------------------
	-- HEALING
	-------------------------
	[44] = {
		id          = "skill_healing",
		label       = label(_"Healing"),
		image       = "attacks/entangle.png",
		description = header_passive().._"Gain <i><ref dst='ability_heals_8'>heals +8</ref></i> and <i><ref dst='ability_cures'>cures</ref> abilities</i>.",
	},
	-------------------------
	-- INTERDICT
	-------------------------
	[45] = {
		id          = "skill_interdict",
		label       = label(_"Interdict"),
		image       = "attacks/kelp.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>16 XP</span>, щоб виростити ліс на сусідній порожній клітинці до скасування.\n           Суходіл стає непрохідним, а вода вкривається деревами.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>16 XP</span> to grow a forest on an adjacent empty hex until cancelled.\n           Land becomes impassable, water becomes covered in trees.",
		xp_cost=16,
	},
	-------------------------
	-- DAZZLE
	-------------------------
	[46] = {
		id          = "skill_dazzle",
		label       = label(_"Dazzle"),
		image       = "attacks/fire-blast.png",
		description = header_attack().._"Ranged 3x3 fire. A unit it hits is blinded until the end of the turn.\n           Blinded units have their attacks disabled and cannot enforce a <ref dst='movement'>ZoC</ref>.",
	},
	-------------------------
	-- STING
	-------------------------
	[47] = {
		id          = "skill_sting",
		label       = label(_"Sting"),
		image       = "attacks/spear-magic.png",
		description = header_attack().._"Melee 17x2 pierce, <i><ref dst='weaponspecial_impale'>impale</ref></i>.\n           An adjacent enemy that moves out of reach takes <i>14 pierce</i> damage.",
	},
	-------------------------
	-- UNDEATH
	-------------------------
	[48] = {
		id          = "skill_undeath",
		label       = label(_"Undeath"),
		image       = "icons/locked.png",
		description = header_passive().._"Every <ref dst='..race_human'>human</ref> that dies anywhere on the battlefield rises on your side.\n           <i>Level 1</i> dead rise as a <ref dst='unit_Walking Corpse'>Walking Corpse</ref>, <i>level 2</i> and above as a <ref dst='unit_Soulless'>Soulless</ref>.",
	},
	-------------------------
	-- SACRIFICE
	-------------------------
	[49] = {
		id          = "skill_soulbound",
		label       = label(_"Sacrifice"),
		image       = "icons/locked.png",
		description = header_passive().._"Every hit you take heals you to full and is passed on to a random ally instead.\n           That ally takes <i>100%</i> of the damage, and the blow can kill it.",
	},
	-------------------------
	-- RUBY COMET
	-------------------------
	[50] = {
		id          = "skill_ruby_comet",
		label       = label(_"Comet"),
		image       = "icons/locked.png",
		description = header_attack().._"Ranged 24x4 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>.\n           Meteors fall from the sky onto the target.",
	},
	-------------------------
	-- HAUNT
	-------------------------
	[51] = {
		id          = "skill_haunt",
		label       = label(_"Haunt"),
		image       = "icons/locked.png",
		-- #po: Витратьте <span color='#c06a61' style='italic'>свою атаку</span>, щоб підняти <i>4</i> <ref dst='unit_Ghost'>Привидів</ref> 1 рівня на вільних клітинках навколо себе.\n           Привиди не можуть рухатися чи атакувати у хід своєї появи.
		description = header_spell().._"Spend <span color='#c06a61' style='italic'>your attack</span> to raise <i>4</i> level 1 <ref dst='unit_Ghost'>Ghosts</ref> on free hexes around you.\n           The ghosts cannot move or attack on the turn they appear.",
		atk_cost=1,
	},
	-------------------------
	-- FROSTBITE
	-------------------------
	[52] = {
		id          = "skill_frostbite",
		label       = label(_"Frostbite"),
		image       = "attacks/spear-magic.png",
		description = header_attack().._"Melee 17x2 cold, <i><ref dst='weaponspecial_frostbite'>frostbite</ref></i>.\n           A unit it hits has <i>0 MP</i> until the end of its next turn. It can still attack.",
	},
	-------------------------
	-- TELEPORT
	-------------------------
	[53] = {
		id          = "skill_teleport",
		label       = label(_"Teleport"),
		image       = "icons/relocate.png",
		description = header_passive().._"Gain the <i><ref dst='ability_teleport'>teleport</ref></i> ability.",
	},
	-------------------------
	-- POSSESS
	-------------------------
	[54] = {
		id          = "skill_possess",
		label       = label(_"Possess"),
		image       = "attacks/gaze-horhami.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>20 XP</span> to control an adjacent enemy of your level or lower until your turn ends.\n           It acts with full MP and attacks. Leaders cannot be possessed.",
		xp_cost     = 20,
	},
	-------------------------
	-- MARK
	-------------------------
	[55] = {
		id          = "skill_mark",
		label       = label(_"Mark"),
		image       = "attacks/circle-destr.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>10 XP</span> to mark an enemy. Attacks against it deal <i>double damage</i> until your next turn.\n"..header_radius().._"<i>2 hexes.</i>",
		xp_cost     = 10,
	},
	-------------------------
	-- DREAD
	-------------------------
	[56] = {
		id          = "skill_dread",
		label       = label(_"Dread"),
		image       = "attacks/devour.png",
		description = header_passive().._"Adjacent enemies deal <i>25% less damage</i>.",
	},
	-------------------------
	-- LIFETRADE
	-------------------------
	[57] = {
		id          = "skill_lifetrade",
		label       = label(_"Lifetrade"),
		image       = "attacks/pain-missile-big.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>14 XP</span> to swap your HP percentage with an adjacent enemy.",
		xp_cost     = 14,
	},
	-------------------------
	-- RALLY
	-------------------------
	[58] = {
		id          = "skill_rally",
		label       = label(_"Rally"),
		image       = "icons/combined-arms.png",
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to give every adjacent ally <i>+1 attack</i> this turn.",
		xp_cost     = 12,
	},
	-------------------------
	-- SOULTRAP
	-------------------------
	[59] = {
		id          = "skill_soultrap",
		label       = label(_"Soultrap"),
		image       = "attacks/wail.png",
		description = header_passive().._"Every living enemy you kill rises on your side as a <ref dst='unit_Ghost'>Ghost</ref>.",
	},
	-------------------------
	-- SUMMON MUD
	-------------------------
	[60] = {
		id          = "skill_summon_mud",
		label       = label(_"Summon Mud"),
		image       = "icons/summon-mud.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>6 XP</span>, щоб закликати <i>Грязьовика</i> на сусідню клітинку.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>6 XP</span> to summon a <i><ref dst='unit_Mudcrawler'>Mudcrawler</ref></i> on an adjacent hex.",
		xp_cost     = 6,
	},
	-------------------------
	-- SUMMON ROCK
	-------------------------
	[61] = {
		id          = "skill_summon_rock",
		label       = label(_"Summon Rock"),
		image       = "icons/summon-rock.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>10 XP</span>, щоб закликати <i>Кам'яного елементаля</i> на сусідню клітинку.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>10 XP</span> to summon a <i><ref dst='unit_Elemental Rock'>Rock Elemental</ref></i> on an adjacent hex.",
		xp_cost     = 10,
	},
	-------------------------
	-- BEND EARTH
	-------------------------
	[62] = {
		id          = "skill_bend_earth",
		label       = label(_"Bend Earth"),
		image       = "icons/landmass.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>12 XP</span>, щоб зробити клітинки в обраному напрямку непрохідними на <b>2 ходи</b>.\n           Юніти на них <i>скам'яніють</i>.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to make the hexes in a chosen direction impassable for <b>2 turns</b>.\n           Units on them are <i><ref dst='weaponspecial_petrifies'>petrified</ref></i>.",
		xp_cost     = 12,
	},
	-------------------------
	-- BEND NATURE
	-------------------------
	[63] = {
		id          = "skill_bend_nature",
		label       = label(_"Bend Nature"),
		image       = "attacks/kelp.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>8 XP</span>, щоб живопліт пробіг <b>4</b> клітинки в обраному напрямку.\n           Вороги на його шляху <i>сповільнюються</i>.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to send a hedge through <b>4</b> hexes in a chosen direction.\n           Enemies in its path are <i><ref dst='weaponspecial_slows'>slowed</ref></i>.",
		xp_cost     = 8,
	},
	-------------------------
	-- RIFT
	-------------------------
	[64] = {
		id          = "skill_rift",
		label       = label(_"Rift"),
		image       = "icons/cataclysm.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>40 XP</span> та <span color='#c06a61' style='italic'>вашу атаку</span>, щоб поранити всіх у радіусі 3 клітинок на 40%-80%\n           їхніх поточних ОЗ. Спалює ліси й руйнує замки та села.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>40 XP</span> and <span color='#c06a61' style='italic'>your attack</span> to injure everyone in a 3-hex radius for 40%-80%\n           of their current HP. Burns forest and levels castles/villages.",
		xp_cost=40, atk_cost=1,
	},
	-------------------------
	-- EARTHSHAKE
	-------------------------
	[65] = {
		id          = "skill_earthshake",
		label       = label(_"Earthshake"),
		image       = "attacks/rock_thrown.png",
		-- #po: Дальня атака 12x3 дробляча, <i>магічна</i>.
		description = header_attack().._"Ranged 12x3 impact, <i><ref dst='weaponspecial_magical'>magical</ref></i>.",
	},
	-------------------------
	-- INVINCIBLE
	-------------------------
	[66] = {
		id          = "skill_invincible",
		label       = label(_"Invincible"),
		image       = "attacks/bubble.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>12 XP</span>, щоб зробити сусіднього союзника невразливим до вашого наступного ходу.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>12 XP</span> to make an adjacent ally <i>invulnerable</i> until your next turn.",
		xp_cost     = 12,
	},
	-------------------------
	-- SACRIFICE
	-------------------------
	[67] = {
		id          = "skill_sacrifice",
		label       = label(_"Sacrifice"),
		image       = "attacks/curse.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>8 XP</span>, щоб позначити сусіднього юніта. Якщо він помре до вашого наступного ходу, він вибухне,\n           завдавши 15-20 вогняної шкоди кожному сусідньому юніту. Вороги лишаються щонайменше з 1 ОЗ.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to mark an adjacent unit. If it dies before your next turn, it explodes,\n           dealing <i>15-20 fire</i> damage to every adjacent unit. Enemies are left with at least 1 HP.",
		xp_cost     = 8,
	},
	-------------------------
	-- PROVOKE
	-------------------------
	[68] = {
		id          = "skill_provoke",
		label       = label(_"Provoke"),
		image       = "attacks/heater-shield.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>4 XP</span>. До кінця свого наступного ходу сусідні вороги можуть атакувати лише вас.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>4 XP</span>. Until the end of their next turn, adjacent enemies can only attack you.",
		xp_cost     = 4,
	},
	-------------------------
	-- HEROISM
	-------------------------
	[69] = {
		id          = "skill_heroism",
		label       = label(_"Heroism"),
		image       = "icons/crossed_sword_and_hammer.png",
		-- #po: Сусідні союзники завдають на <i>50% більше</i> шкоди, коли атакують ворога вищого рівня.
		description = header_passive().._"Adjacent allies deal <i>50% more</i> damage when attacking a higher-level enemy.",
	},
	-------------------------
	-- FIREBOLT
	-------------------------
	[70] = {
		id          = "skill_firebolt",
		label       = label(_"Firebolt"),
		image       = "attacks/ember.png",
		-- #po: Дальня атака 8x3 вогняна, <i>магічна</i>, <i>пробиває</i>.\n           Кожне влучання завдає ще й <i>8 вогняної</i> шкоди юніту одразу за ціллю.
		description = header_attack().._"Ranged 8x3 fire, <i><ref dst='weaponspecial_magical'>magical</ref></i>, <i><ref dst='weaponspecial_penetrates'>penetrates</ref></i>.\n           Each hit also deals <i>8 fire</i> damage to the unit right behind the target.",
	},
	-------------------------
	-- SEAL
	-------------------------
	[71] = {
		id          = "skill_seal",
		label       = label(_"Seal"),
		image       = "attacks/circle-basic.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>8 XP</span>, щоб перетворити на камінь сусіднього юніта до вашого наступного ходу.\n           Камінь не може діяти, і його не можна атакувати.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to <i><ref dst='weaponspecial_petrifies'>petrify</ref></i> an adjacent unit until your next turn.\n           Petrified units cannot act or be attacked.",
		xp_cost     = 8,
	},
	-------------------------
	-- MEMORY
	-------------------------
	[72] = {
		id          = "skill_memory",
		label       = label(_"Memory"),
		image       = "attacks/magic-astral.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>8 XP</span>, щоб прикликати привида сусіднього союзника до його першого бою або вашого наступного ходу.\n           Він літає, має половину ОЗ і завдає містичної шкоди.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>8 XP</span> to call the ghost of an adjacent ally until its first fight or your next turn.\n           It flies, has half the HP and deals arcane damage.",
		xp_cost     = 8,
	},
	-------------------------
	-- SOULFLIGHT
	-------------------------
	[73] = {
		id          = "skill_soulflight",
		label       = label(_"Soulflight"),
		image       = "attacks/fireball-blue.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>24 XP</span>, щоб послати духа світла крізь <b>5</b> клітинок в обраному напрямку.\n           Він завдає ворогам <i>30 містичної</i> шкоди й лікує союзників на <i>30 ОЗ</i>.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>24 XP</span> to send a spirit of light through <b>5</b> hexes in a chosen direction.\n           It deals <i>30 arcane</i> damage to enemies and heals allies for <i>30 HP</i>.",
		xp_cost     = 24,
	},
	-------------------------
	-- SPECTRE
	-------------------------
	[74] = {
		id          = "skill_spectre",
		label       = label(_"Spectre"),
		image       = "attacks/scream.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>24 XP</span>, щоб полишити своє тіло й битися як <i>Фантом</i>, доки не скасуєте.\n           Якщо Фантом загине, ви прокинетеся. Якщо загине безпорадне тіло, загинете й ви.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>24 XP</span> to leave your body and fight as a <i><ref dst='unit_Spectre'>Spectre</ref></i> until cancelled.\n           If the Spectre dies, you wake up. If your helpless body dies, so do you.",
		xp_cost     = 24,
	},
	-------------------------
	-- LIGHT SPIRITS
	-------------------------
	[75] = {
		id          = "skill_light_spirits",
		label       = label(_"Light Spirits"),
		image       = "attacks/faerie-fire.png",
		-- #po: Ваші полеглі воїни одразу стають <i>Духами Світла</i> й лишаються у вашому війську.
		description = header_passive().._"Your fallen soldiers immediately rise as <i><ref dst='unit_Spirit Light'>Light Spirits</ref></i> and stay in your army.",
	},
	-------------------------
	-- ZENITH
	-------------------------
	[76] = {
		id          = "skill_zenith",
		label       = label(_"Zenith"),
		image       = "attacks/missile-kharos.png",
		-- #po: Використайте <span color='#00bbe6' style='italic'>28 XP</span>, щоб назавжди подвоїти ОЗ, шкоду й рух одного союзника за раз.
		description = header_spell().._"Spend <span color='#00bbe6' style='italic'>28 XP</span> to permanently double the HP, damage and movement of one ally at a time. \n"..header_radius().._"<i>4 hexes.</i>",
		xp_cost     = 28,
	},
}

--###############################
-- LOCKED INDICATOR
--###############################
local locked = {
	id          = "skill_locked",
	label       = label("<span color='grey'>Locked</span>"),
	image       = "icons/locked.png",
	description = "<span color='grey'>This option is not available yet.</span>",
}

return {
	--###############################
    -- LOCKED INDICATOR
    --###############################
	locked = {
	id          = "skill_locked",
	label       = label("<span color='grey'>Locked</span>"),
	image       = "icons/locked.png",
	description = "<span color='grey'>This option is not available yet.</span>",
    },
	skill_set = skill_set,
}
