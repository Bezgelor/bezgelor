defmodule BezgelorWorld.Tradeskills.Admin do
  @moduledoc """
  What the portal shows and changes for tradeskills (the character
  Tradeskills tab and the admin Tradeskills page): a character's
  tradeskills, schematics, supply satchel and craft in progress; the
  schematic browser; the gathering node spawns per world.

  Changes write the database; an online character sees them at its next
  world entry (ServerProfessionsLoad), as the research doc notes.
  """

  alias BezgelorData.Store
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorWorld.{SupplySatchel, Tradeskills}
  alias BezgelorWorld.Tradeskills.Rules

  @harvest_unit 5

  # -- a character -------------------------------------------------------------------

  @doc "A character's tradeskill state for the portal."
  @spec character(integer()) :: map()
  def character(cid) do
    stored = Db.list_schematics(cid)
    state = Db.crafting_state(cid)

    %{
      tradeskills:
        for t <- Tradeskills.list(cid) do
          tier = Rules.tier(t.tradeskill_id, t.xp)
          next = Data.tier(t.tradeskill_id, tier + 1)

          %{
            id: t.tradeskill_id,
            name: Data.name(t.tradeskill_id),
            tier: tier,
            xp: t.xp,
            next_tier_xp: next && next.requiredXp,
            active: t.active,
            kind: kind(t.tradeskill_id),
            talent_points: t.talent_points,
            talents: Enum.reject(t.talents || [], &(&1 == 0))
          }
        end,
      schematics:
        for s <- stored do
          row = Data.schematic(s.schematic_id)

          %{
            id: s.schematic_id,
            name: schematic_name(row),
            tradeskill: Data.name(s.tradeskill_id),
            learned: s.learned,
            discovered: s.discovery_x != nil,
            coordinates: if(s.discovery_x, do: {Float.round(s.discovery_x, 2), Float.round(s.discovery_y, 2)})
          }
        end,
      satchel:
        for {material_id, amount} <- cid |> SupplySatchel.load() |> Enum.sort() do
          item_id = (Data.material(material_id) || %{}) |> Map.get(:item2IdStatRevolution, 0)
          %{material_id: material_id, item_id: item_id, name: item_name(item_id), amount: amount}
        end,
      bonuses: bonuses(cid),
      cooldown_s: Tradeskills.cooldown_remaining(cid),
      swaps: state.relearn_count,
      current_craft: state.current_craft
    }
  end

  # The bonuses in effect (talents and achievement grants) with the client's text.
  defp bonuses(cid) do
    cid
    |> Tradeskills.modifiers()
    |> Enum.group_by(& &1.bonus_id)
    |> Enum.map(fn {id, effects} ->
      text =
        case Data.bonus(id) do
          %{localizedTextIdTooltip: t} when t != 0 -> BezgelorData.get_text(t)
          _ -> :error
        end

      %{id: id, text: with({:ok, t} <- text, do: t) |> bonus_text(), types: Enum.map(effects, & &1.type)}
    end)
    |> Enum.sort_by(& &1.id)
  end

  defp bonus_text(text) when is_binary(text), do: text
  defp bonus_text(_), do: ""

  defp kind(id) do
    cond do
      Data.harvesting?(id) and Data.hobby?(id) -> "hobby (gathering)"
      Data.hobby?(id) -> "hobby"
      Data.always_known?(id) -> "known by all"
      Data.harvesting?(id) -> "gathering"
      Data.coordinate?(id) -> "crafting (grid)"
      Data.gear?(id) -> "crafting (circuit)"
      true -> "crafting"
    end
  end

  @doc "Set a tradeskill's XP (known and active)."
  def set_xp(cid, tradeskill_id, xp), do: Tradeskills.admin_set_xp(cid, tradeskill_id, xp)

  @doc "Teach a schematic."
  def teach(cid, schematic_id) do
    case Tradeskills.teach_schematic(cid, schematic_id, :admin) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  @doc "Forget a stored schematic."
  def forget(cid, schematic_id) do
    if Db.forget_schematic(cid, schematic_id) > 0, do: :ok, else: {:error, :not_stored}
  end

  @doc "Clear the relearn cooldown."
  def clear_cooldown(cid), do: Tradeskills.admin_clear_cooldown(cid)

  @doc "Set a supply satchel slot (by the item it holds), capped at the slot limit."
  def set_satchel(cid, item_id, amount) do
    case SupplySatchel.material_id(item_id) do
      nil ->
        {:error, :not_a_material}

      material_id ->
        amount = amount |> max(0) |> min(SupplySatchel.limit())

        written =
          BezgelorDb.WriteBehind.transaction(cid, fn ->
            Db.lock_character!(cid)
            before = SupplySatchel.load(cid)
            SupplySatchel.save(cid, before, Map.put(before, material_id, amount))
            amount - Map.get(before, material_id, 0)
          end)

        with {:ok, delta} <- written do
          BezgelorWorld.EconomyEvents.items(cid, [{item_id, delta}], :admin)
          :ok
        end
    end
  end

  @doc "Forget the craft in progress."
  def clear_craft(cid), do: Db.put_current_craft(cid, nil)

  # -- schematics ------------------------------------------------------------------

  @doc """
  Schematics for the browser: `opts` `:tradeskill` (id), `:tier`, `:search`
  (output name), `:limit` (100, or 1,200 for one tradeskill).
  """
  @spec schematics(keyword()) :: [map()]
  def schematics(opts \\ []) do
    tradeskill = Keyword.get(opts, :tradeskill)
    tier = Keyword.get(opts, :tier)
    search = opts |> Keyword.get(:search, "") |> String.downcase()
    limit = Keyword.get(opts, :limit, if(tradeskill, do: 1200, else: 100))

    rows = if tradeskill, do: Data.schematics(tradeskill), else: Store.list(:tradeskill_schematics)

    rows
    |> Enum.filter(&(tier == nil or &1.tier == tier))
    |> Enum.sort_by(&{&1.tradeSkillId, &1.tier, &1.id})
    |> Stream.map(&schematic_view/1)
    |> Stream.filter(&(search == "" or String.contains?(String.downcase(&1.name), search)))
    |> Enum.take(limit)
  end

  @doc "One schematic for the browser, or nil."
  def schematic(id) do
    case Data.schematic(id) do
      nil -> nil
      row -> schematic_view(row) |> Map.put(:variants, Enum.map(Data.variants(id), &schematic_view/1))
    end
  end

  defp schematic_view(row) do
    %{
      id: row.id,
      name: schematic_name(row),
      tradeskill_id: row.tradeSkillId,
      tradeskill: Data.name(row.tradeSkillId),
      tier: row.tier,
      flags: flag_names(row),
      parent: row.tradeskillSchematic2IdParent,
      output: {row.item2IdOutput, row.outputCount},
      materials: for({item, n} <- Data.materials(row), do: %{item_id: item, name: item_name(item), count: n}),
      taught: Map.get(row, :taughtBySpell, false),
      grid: if(Data.variant?(row), do: %{x: row.vectorX, y: row.vectorY, radius: row.radius, angle: row.discoverableAngle})
    }
  end

  defp flag_names(row) do
    [
      {Data.auto_learn?(row), "auto-learn"},
      {Data.discoverable?(row), "discoverable"},
      {Data.one_use?(row), "one-use"},
      {Data.auto_craft?(row), "auto-craft"}
    ]
    |> Enum.filter(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp schematic_name(nil), do: "?"
  defp schematic_name(row), do: item_name(row.item2IdOutput)

  @doc "An item's name, or `Item <id>`."
  def item_name(0), do: "-"

  def item_name(item_id) do
    case BezgelorData.get_item_with_name(item_id) do
      {:ok, %{name: name}} when is_binary(name) and name != "" -> String.replace(name, ~r/\{p:[^}]*\}/, "")
      _ -> "Item #{item_id}"
    end
  rescue
    _ -> "Item #{item_id}"
  end

  # -- gathering nodes ---------------------------------------------------------------

  @doc """
  Gathering node spawns: `[%{world_id, zone, nodes: [%{creature_id, name,
  tradeskill, tier, spawns}]}]`, from the HarvestUnit object spawns.
  """
  @spec node_spawns() :: [map()]
  def node_spawns do
    for {world_id, zone} <- spawn_worlds(), spawns = harvest_spawns(zone), spawns != [] do
      nodes =
        spawns
        |> Enum.frequencies_by(& &1.creature_id)
        |> Enum.map(fn {creature_id, count} ->
          info = Data.harvest_node(creature_id)

          %{
            creature_id: creature_id,
            name: creature_name(creature_id),
            tradeskill: if(info && info.tradeskill_id, do: Data.name(info.tradeskill_id), else: "none"),
            tier: info && info.tier,
            spawns: count
          }
        end)
        |> Enum.sort_by(&{&1.tradeskill, &1.tier || 0, &1.creature_id})

      %{world_id: world_id, zone: Map.get(zone, :zone_name, ""), total: length(spawns), nodes: nodes}
    end
    |> Enum.sort_by(& &1.world_id)
  end

  @doc "The positions of one node creature's spawns in a world."
  @spec node_positions(non_neg_integer(), non_neg_integer()) :: [[float()]]
  def node_positions(world_id, creature_id) do
    case Store.get_creature_spawns(world_id) do
      {:ok, zone} -> for s <- harvest_spawns(zone), s.creature_id == creature_id, do: s.position
      _ -> []
    end
  end

  defp spawn_worlds do
    for zone <- Store.list(:creature_spawns), do: {zone.world_id, zone}
  rescue
    _ -> []
  end

  defp harvest_spawns(zone), do: zone |> Map.get(:object_spawns, []) |> Enum.filter(&(Map.get(&1, :entity_type) == @harvest_unit))

  defp creature_name(creature_id) do
    case BezgelorData.get_creature_with_name(creature_id) do
      {:ok, %{name: name}} when name != "" -> String.replace(name, ~r/\{p:[^}]*\}/, "")
      _ -> "Creature #{creature_id}"
    end
  rescue
    _ -> "Creature #{creature_id}"
  end
end
