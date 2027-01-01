defmodule BezgelorWorld.Items.Openability do
  @moduledoc """
  Which "boxes" a player can open, by mechanism (an audit of the static data, not a list of items).

  A box is an item the player opens from the bags to get something else. The client has three ways
  to open one, and each is a mechanism with its own server code:

    * `:loot_bag`: Item2 category 138 (Item2Types 447 to 451: PvP chests, tradeskill bags, loot bags,
      dye bags, decor chests). The client sends ClientItemUseLootBag and the server answers from
      `BezgelorWorld.Crafting.LootBags`; no client table holds the contents, so an item opens only
      when a designed or data-backed rule names them.
    * `:salvage_container`: an item SalvageException names although its type is not gear (supply bags,
      kits, scrap boxes, rune sacks, carcasses, dye collections). The same message; the same rule.
    * `:item_spell`: the item's ItemSpecial casts a spell on use (ClientItemUse). It opens when every
      "gives something" effect row of the spell and of the spells it leads to is one the caster runs
      (`BezgelorWorld.Spell.EffectCoverage`). `open_effect_types/0` lists the effect types that give
      something.
    * `:quest_start`: an item that starts a quest (the client builds the offer itself).

  `table/0` groups every such item by mechanism and effect kind and counts how many open now. It is
  the audit behind the box report; `mix bezgelor.items.openable` prints it. `classify/1` answers for
  one item.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Crafting.{LootBags, QuestSalvage, Salvage}
  alias BezgelorWorld.Spell.EffectCoverage

  # Spell4Effects types that give the player something that stays (the semantic registry's names).
  @open_effects %{
    38 => :schematic,
    43 => :give_item,
    44 => :give_loot_table,
    62 => :vacuum_loot,
    66 => :title,
    78 => :ability_points,
    92 => :achievement,
    101 => :xp,
    110 => :dye,
    120 => :xp,
    122 => :prestige,
    123 => :pet_flair,
    125 => :mount,
    127 => :augment,
    128 => :augment_power,
    136 => :vanity_pet
  }

  @type classification :: %{
          mechanism: :loot_bag | :salvage_container | :item_spell | :quest_start,
          kind: atom(),
          openable: boolean(),
          cause: atom() | nil
        }

  @doc "The effect types that give something, with the kind each is grouped under."
  @spec open_effect_types() :: %{non_neg_integer() => atom()}
  def open_effect_types, do: @open_effects

  @doc "The box class of an Item2 row (a map with `id`, `type_id`, `category_id`), or nil when it is not a box."
  @spec classify(map()) :: classification() | nil
  def classify(%{id: id} = item) do
    cond do
      loot_bag?(item) -> contents_class(id, :loot_bag, :loot_bag)
      container_exception?(item) -> container_class(item)
      true -> spell_class(id)
    end
  end

  defp contents_class(id, mechanism, kind) do
    if LootBags.contents(id) || QuestSalvage.contents(id),
      do: %{mechanism: mechanism, kind: kind, openable: true, cause: nil},
      else: %{mechanism: mechanism, kind: kind, openable: false, cause: :no_contents}
  end

  defp loot_bag?(%{type_id: type, category_id: category}), do: category == 138 or LootBags.container_type?(type)

  # SalvageException names the item, and its type is not gear (a Salvage table type) or a cloth salvageable
  defp container_exception?(%{id: id, type_id: type}) do
    BezgelorData.Tradeskills.salvage_exception(id) != nil and type != 453 and not BezgelorData.Tradeskills.salvage_type?(type)
  end

  # Supply bags, scrap boxes and carcasses (the client lists them as salvageable) roll the generic designed
  # materials yield, not their contents: they open, as a roll. The rest need a contents rule (a loot bag's, or a
  # quest's salvage item, `BezgelorWorld.Crafting.QuestSalvage`).
  defp container_class(%{id: id, type_id: type}) do
    # one everybody can claim again is refused (`Salvage.salvage/3`)
    if Salvage.rolls_materials?(type) and not BezgelorWorld.Account.Items.claimable_again?(id),
      do: %{mechanism: :salvage_container, kind: kind_of_type(type), openable: true, cause: nil},
      else: contents_class(id, :salvage_container, kind_of_type(type))
  end

  defp kind_of_type(type) do
    case type do
      212 -> :supply_bag
      199 -> :scrap_box
      349 -> :dye_collection
      t when t in [531, 535] -> :rune_sack
      t when t in [562, 563] -> :lockbox
      t when t in [400, 401, 402, 403] -> :carcass
      _ -> :other_container
    end
  end

  defp spell_class(id) do
    case Store.get_item_special(id) do
      %{spell4IdOnActivate: spell} when spell > 0 ->
        rows = spell |> List.wrap() |> EffectCoverage.closure() |> Enum.flat_map(&Store.get_spell4_effects/1)
        open = Enum.filter(rows, &Map.has_key?(@open_effects, Map.get(&1, :effectType, 0)))

        case open do
          [] ->
            nil

          rows ->
            kinds = rows |> Enum.map(&@open_effects[&1.effectType]) |> Enum.uniq() |> Enum.sort()
            blocked = Enum.reject(rows, &(EffectCoverage.outcome(&1) in [:handled, :visual]))

            %{
              mechanism: :item_spell,
              kind: Enum.join(kinds, "+") |> String.to_atom(),
              openable: blocked == [],
              cause: if(blocked == [], do: nil, else: :unhandled_effect)
            }
        end

      _ ->
        if Store.item_quest_activation(id) > 0,
          do: %{mechanism: :quest_start, kind: :quest_start, openable: true, cause: nil},
          else: nil
    end
  end

  @doc "Every box in the item table with its class: `[{item_id, classification}]`."
  @spec all() :: [{non_neg_integer(), classification()}]
  def all do
    for item <- Store.list(:items), class = classify(item), do: {item.id, class}
  end

  @doc """
  The audit table: `[%{mechanism, kind, items, openable, blocked, cause}]`, largest groups first.
  `cause` is the most common reason the blocked items stay shut.
  """
  @spec table() :: [map()]
  def table do
    all()
    |> Enum.group_by(fn {_, c} -> {c.mechanism, c.kind} end)
    |> Enum.map(fn {{mechanism, kind}, rows} ->
      open = Enum.count(rows, fn {_, c} -> c.openable end)
      causes = for {_, %{cause: cause}} <- rows, cause, do: cause

      %{
        mechanism: mechanism,
        kind: kind,
        items: length(rows),
        openable: open,
        blocked: length(rows) - open,
        cause: causes |> Enum.frequencies() |> Enum.max_by(&elem(&1, 1), fn -> {nil, 0} end) |> elem(0)
      }
    end)
    |> Enum.sort_by(&{-&1.items, &1.mechanism})
  end

  @doc "Totals of `table/0`: `%{items, openable, blocked}`."
  @spec totals([map()]) :: map()
  def totals(table) do
    %{
      items: Enum.sum(Enum.map(table, & &1.items)),
      openable: Enum.sum(Enum.map(table, & &1.openable)),
      blocked: Enum.sum(Enum.map(table, & &1.blocked))
    }
  end

  @doc "The table as text (the task and the report print it)."
  @spec render([map()]) :: String.t()
  def render(table) do
    header = "mechanism | kind | items | openable | blocked | cause"

    lines =
      for r <- table do
        "#{r.mechanism} | #{r.kind} | #{r.items} | #{r.openable} | #{r.blocked} | #{r.cause || "-"}"
      end

    t = totals(table)
    Enum.join([header | lines] ++ ["total | | #{t.items} | #{t.openable} | #{t.blocked} |"], "\n")
  end
end
