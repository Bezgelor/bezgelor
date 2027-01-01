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
    InstanceCreated,
    MarketListed,
    MarketTraded,
    ProgressLoaded,
    SpawnStats,
    VendorStock,
    XpAward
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
      :market_traded
    ]

  @doc "The example payloads of `hook` (an empty list for a hook without fixtures)."
  @spec payloads(atom()) :: [struct()]
  def payloads(:xp_award),
    do: [
      XpAward.new(100, 2, character_id: 1, level: 10, realm_id: BezgelorCore.Realm.id()),
      XpAward.new(2_500, 3, character_id: 1, level: 30, realm_id: BezgelorCore.Realm.id()),
      XpAward.new(100, 1, character_id: 1, level: 10, realm_id: BezgelorCore.Realm.id())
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

  def payloads(_hook), do: []
end
