defmodule Bezgelor.Hooks.Fixtures do
  @moduledoc """
  Example payloads for every hook of a hook API version, for a module's tests and for `mix bezgelor.module.check`,
  which runs each declared filter against them. They are built by hand to be typical, not recorded from play;
  a module's own tests add the cases that matter to it.

      Bezgelor.Hooks.Fixtures.payloads(:xp_award)
      #=> [%Bezgelor.Hooks.XpAward{...}, ...]
  """

  alias Bezgelor.Hooks.{
    AchievementCompleted,
    CharacterDeleted,
    CharacterLevelUp,
    InstanceCreated,
    MarketListed,
    MarketTraded,
    MayEquip,
    MayInstallRune,
    MayInteract,
    PlayerDeath,
    PlayerLogin,
    ProgressLoaded,
    QuestCompleted,
    ReputationChanged,
    RestAccrual,
    SpawnStats,
    VendorStock,
    XpAward,
    ZoneExplored
  }

  @doc "The hook API version the fixtures are written for."
  @spec api_version() :: String.t()
  def api_version, do: Bezgelor.Hooks.api_version()

  @doc "Every hook there is a fixture for."
  @spec hooks() :: [atom()]
  def hooks,
    do: [
      :xp_award,
      :progress_loaded,
      :instance_created,
      :creature_spawn_stats,
      :vendor_stock,
      :achievement_completed,
      :market_listed,
      :market_traded,
      :may_equip,
      :may_install_rune,
      :may_interact,
      :player_death,
      :rest_accrual,
      :character_deleted,
      :player_login,
      :character_level_up,
      :quest_completed,
      :zone_explored,
      :reputation_changed
    ]

  @doc "The hooks that are checks (`check/3`)."
  @spec checks() :: [atom()]
  def checks, do: [:may_equip, :may_install_rune, :may_interact]

  @doc "The hooks that are events (`handle_event/3`). `player_death` is a filter as well."
  @spec events() :: [atom()]
  def events,
    do: [
      :achievement_completed,
      :market_listed,
      :market_traded,
      :character_deleted,
      :player_death,
      :player_login,
      :character_level_up,
      :quest_completed,
      :zone_explored,
      :reputation_changed
    ]

  @doc "The hooks that are filters (`filter/3`)."
  @spec filters() :: [atom()]
  def filters,
    do: [
      :xp_award,
      :progress_loaded,
      :instance_created,
      :creature_spawn_stats,
      :vendor_stock,
      :player_death,
      :rest_accrual
    ]

  @doc "The example payloads of `hook` (an empty list for a hook without fixtures)."
  @spec payloads(atom()) :: [struct()]
  def payloads(:xp_award),
    do: [
      XpAward.new(100, 2,
        character_id: 1,
        level: 10,
        realm_id: BezgelorCore.Realm.id(),
        source: :kill,
        creature_id: 1,
        creature_level: 12,
        place: :open,
        near: fn -> [2] end
      ),
      XpAward.new(2_500, 3,
        character_id: 1,
        level: 30,
        realm_id: BezgelorCore.Realm.id(),
        source: :quest,
        place: :open
      ),
      XpAward.new(900, 17,
        character_id: 1,
        level: 30,
        realm_id: BezgelorCore.Realm.id(),
        source: :event,
        level_adjusted: true,
        place: :instance
      ),
      XpAward.new(100, 1,
        character_id: 1,
        level: 10,
        realm_id: BezgelorCore.Realm.id(),
        source: :gm
      )
    ]

  def payloads(:progress_loaded),
    do: [
      %ProgressLoaded{character_id: 1, account_id: 1, completed_ids: [1, 2, 3]},
      %ProgressLoaded{character_id: 2, account_id: 1, completed_ids: []}
    ]

  def payloads(:instance_created),
    do: [
      %InstanceCreated{
        world_id: 1000,
        instance_id: 1,
        kind: :dungeon,
        group_size: 1,
        capacity: 5
      },
      %InstanceCreated{world_id: 1001, instance_id: 2, kind: :raid, group_size: 20, capacity: 20}
    ]

  def payloads(:creature_spawn_stats),
    do: [
      %SpawnStats{creature_id: 1, level: 20},
      %SpawnStats{
        creature_id: 2,
        level: 50,
        instance: %{world_id: 1000, kind: :dungeon, scale: %{health: 0.5, damage: 0.6}}
      }
    ]

  def payloads(:vendor_stock),
    do: [
      %VendorStock{creature_id: 1, realm_id: BezgelorCore.Realm.id(), items: []},
      %VendorStock{
        creature_id: 2,
        realm_id: BezgelorCore.Realm.id(),
        items: [%{item_id: 15_891, index: 0}]
      }
    ]

  def payloads(:achievement_completed),
    do: [
      %AchievementCompleted{
        character_id: 1,
        account_id: 1,
        achievement_id: 5,
        at: ~U[2026-12-01 12:00:00Z]
      }
    ]

  def payloads(:market_listed),
    do: [
      %MarketListed{
        kind: :auction,
        item_id: 50_873,
        character_id: 1,
        quantity: 1,
        price: 2_000,
        auction_id: 1,
        min_bid: 500,
        buyout: 2_000
      },
      %MarketListed{
        kind: :order,
        item_id: 15_891,
        character_id: 1,
        quantity: 10,
        price: 100,
        side: :sell,
        order_id: 1
      }
    ]

  def payloads(:market_traded),
    do: [
      %MarketTraded{
        kind: :trade,
        item_id: 15_891,
        quantity: 5,
        amount: 500,
        fee: 25,
        buyer_character_id: 2,
        seller_character_id: 1
      }
    ]

  def payloads(:may_equip),
    do: [
      %MayEquip{
        character_id: 1,
        level: 10,
        realm_id: BezgelorCore.Realm.id(),
        item_id: 15_891,
        slot: 16,
        quality: 2,
        family_id: 2,
        category_id: 8,
        type_id: 51
      },
      %MayEquip{
        character_id: 1,
        level: 50,
        realm_id: BezgelorCore.Realm.id(),
        item_id: 50_873,
        slot: 0,
        quality: 4,
        family_id: 1,
        category_id: 1,
        type_id: 1,
        runes: 2
      }
    ]

  def payloads(:may_install_rune),
    do: [
      %MayInstallRune{
        character_id: 1,
        level: 30,
        realm_id: BezgelorCore.Realm.id(),
        item_id: 50_873,
        rune_item_ids: [1],
        equipped?: true
      }
    ]

  def payloads(:may_interact),
    do:
      for(
        kind <- [:trade, :group, :mail, :group_finder],
        do: %MayInteract{
          kind: kind,
          character_id: 1,
          level: 10,
          other_character_id: 2,
          other_level: 12,
          realm_id: BezgelorCore.Realm.id()
        }
      ) ++
        for(
          kind <- [:market, :group_finder],
          do: %MayInteract{
            kind: kind,
            character_id: 1,
            level: 10,
            realm_id: BezgelorCore.Realm.id()
          }
        )

  def payloads(:player_death),
    do: [
      %PlayerDeath{
        character_id: 1,
        name: "Example",
        level: 20,
        realm_id: BezgelorCore.Realm.id(),
        place: :open,
        world_id: 426,
        zone_id: 1,
        cause: :creature,
        killer: %{type: :creature, name: "Skeech", creature_id: 1, character_id: nil}
      },
      %PlayerDeath{
        character_id: 1,
        name: "Example",
        level: 20,
        realm_id: BezgelorCore.Realm.id(),
        place: :open,
        world_id: 426,
        zone_id: 1,
        cause: :stuck
      }
    ]

  def payloads(:rest_accrual),
    do:
      for(
        source <- [:offline, :housing, :item],
        do: %RestAccrual{
          amount: 500,
          source: source,
          character_id: 1,
          level: 20,
          realm_id: BezgelorCore.Realm.id()
        }
      )

  def payloads(:character_deleted),
    do: [
      %CharacterDeleted{
        character_id: 1,
        account_id: 1,
        realm_id: BezgelorCore.Realm.id(),
        name: "Example",
        level: 20
      }
    ]

  def payloads(:player_login),
    do: [
      %PlayerLogin{
        character_id: 1,
        account_id: 1,
        realm_id: BezgelorCore.Realm.id(),
        name: "Example",
        level: 20
      }
    ]

  def payloads(:character_level_up),
    do: [
      %CharacterLevelUp{
        character_id: 1,
        realm_id: BezgelorCore.Realm.id(),
        name: "Example",
        from: 9,
        level: 10
      }
    ]

  def payloads(:quest_completed),
    do: [
      %QuestCompleted{
        character_id: 1,
        realm_id: BezgelorCore.Realm.id(),
        level: 20,
        quest_id: 6167
      }
    ]

  def payloads(:zone_explored),
    do: [
      %ZoneExplored{
        character_id: 1,
        realm_id: BezgelorCore.Realm.id(),
        level: 20,
        map_zone_id: 17
      }
    ]

  def payloads(:reputation_changed),
    do: [
      %ReputationChanged{
        character_id: 1,
        realm_id: BezgelorCore.Realm.id(),
        faction_id: 260,
        amount: 2_100.0,
        standing: 6,
        from: 5
      }
    ]

  def payloads(_hook), do: []
end
