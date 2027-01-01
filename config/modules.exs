# The server modules compiled into this build: each entry names the module's umbrella app (apps/<app>) and
# the module that `use Bezgelor.Module`. A module is compiled in here and enabled per realm from the admin
# portal; a module that is not listed is not part of the release (also list its app under `releases` in
# the root mix.exs). Read by apps/bezgelor_modules/mix.exs and config/config.exs.
[
  xp_rates: [app: :bezgelor_mod_xp_rates, module: BezgelorMod.XpRates],
  account_achievements: [app: :bezgelor_mod_account_achievements, module: BezgelorMod.AccountAchievements],
  dungeon_scaling: [app: :bezgelor_mod_dungeon_scaling, module: BezgelorMod.DungeonScaling],
  rune_broker: [app: :bezgelor_mod_rune_broker, module: BezgelorMod.RuneBroker],
  auction_bot: [app: :bezgelor_mod_auction_bot, module: BezgelorMod.AuctionBot],
  rulesets: [app: :bezgelor_mod_rulesets, module: BezgelorMod.Rulesets]
]
