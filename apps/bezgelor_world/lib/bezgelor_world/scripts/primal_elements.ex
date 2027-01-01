defmodule BezgelorWorld.Scripts.PrimalElements do
  @moduledoc """
  "Braving the Elements" (9016) in the Nursery of Blighthaven: 50 essences from each of the six Primal Element Chambers,
  which protect their collector from the elements and from Elyona the Mad.

  **The protection.** The client has a buff for each element, "One With Fire" to "One With Logic" (Spell4 72079 to
  72084, "Q9016/Q9017 Elemental Buff"), and "One With the Elements" (58628: resistance to the elements and to Elyona). All seven last only inside the Nursery (their target persistence, Prerequisite
  30651: InSubZone 4310). A recording of the live game (youtube.com/watch?v=pELeR-F4CAE, 2019) shows 58628 on a player
  who had done the quest: it comes with the teleporter into the Nursery (26:40), stays in every chamber, with the six
  elements circling her (45:00), and goes with the way out (51:52). Prerequisite 23844, right after the one that asks
  for 58628, is "9016 Achieved or Completed". So:

    * a player with 9016 achieved or completed has One With the Elements;
    * a player still collecting has the buff of each element whose 50 essences they hold (derived: the buffs' names and
      tags; no recording shows a player on the quest).

  **The abilities.** Two chambers have no essence to pick up, and the client has an action bar for each, tagged with the
  quest: "Life Drain" (57667 shows ActionBarShortcutSet 487: 57668, "Drain Essence of Primal Life from Spiritbound
  Rootbrute, Primal Spirit, and Grove") and "Dig" (57669 shows 488: 57670, "Dig for Essences of Primal Earth"). No table
  grants the two bars. Here a player has one in its chamber while its step is open.

    * Life Drain gives the essences of one kill of its target (`KillDrops`, a guess); the client keeps a creature from
      being drained twice in a minute (Prerequisite 23621).
    * Dig brings up an Excavated Primal Geode (67434), which attacks and leaves its essences like any other. The Jabbithole
      archive's users saw that creature all over the chamber, 155 times, while every other kind stands in a few groups;
      that the dig is where it comes from is a guess.

  docs/design/designed-values.md, "The Nursery of Blighthaven". Logs `[Elements]`.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Prerequisite

  @quest 9_016
  @nursery 4_310
  @count 50
  # The quest's steps in their order: Fire, Air, Logic, Life, Earth, Water.
  @one_with [72_079, 72_082, 72_084, 72_083, 72_081, 72_080]
  @all_elements 58_628
  # Step index => {the chamber's WorldZone, the spell that shows its action bar}.
  @bars %{3 => {2_864, 57_667}, 4 => {2_865, 57_669}}
  @bar_spells for {_step, {_zone, spell}} <- @bars, do: spell
  @spells [@all_elements | @one_with] ++ @bar_spells

  # An aura lands a moment after it was asked for: a change of zone in between finds nothing to take off.
  @look_again_ms 1_500

  @accepted 1
  @done [2, 3]

  @doc "The spells a player has in `zone_id`, by their state of the quest and its progress."
  @spec due(integer() | nil, [non_neg_integer()] | nil, non_neg_integer() | nil) :: [
          pos_integer()
        ]
  def due(state, objectives, zone_id) do
    cond do
      not Prerequisite.in_zone?(@nursery, %{world_zone_id: zone_id}) ->
        []

      state in @done ->
        [@all_elements]

      state == @accepted ->
        progress = objectives || []

        buffs = for {spell, n} <- Enum.zip(@one_with, progress), n >= @count, do: spell

        bars =
          for {step, {^zone_id, spell}} <- @bars, Enum.at(progress, step, 0) < @count, do: spell

        buffs ++ bars

      true ->
        []
    end
  end

  @doc "Is the player on step `index` (0-based) of the quest?"
  @spec collecting?(Context.t(), non_neg_integer(), non_neg_integer()) :: boolean()
  def collecting?(ctx, guid, index) do
    Context.quest_state(ctx, guid, @quest) == @accepted and
      Enum.at(Context.quest_objectives(ctx, guid, @quest) || [], index, @count) < @count
  end

  @doc """
  Has the player earned the protection from fire: 9016 done, or the fifty essences of fire in hand? The buffs say the
  same, but only while the server has the player inside the Nursery (`FireBurn`).
  """
  @spec fireproof?(Context.t(), non_neg_integer()) :: boolean()
  def fireproof?(ctx, guid) do
    case Context.quest_state(ctx, guid, @quest) do
      state when state in @done -> true
      @accepted -> List.first(Context.quest_objectives(ctx, guid, @quest) || [], 0) >= @count
      _ -> false
    end
  end

  # Bound to a world that runs already, by a reload: its players are inside.
  @impl true
  def on_load(ctx), do: Enum.flat_map(players(ctx), &sync(&1.guid, ctx))

  @impl true
  def on_enter_zone(player, world_zone_id, ctx), do: sync(player.guid, world_zone_id, ctx)

  @impl true
  def on_wake(player, ctx), do: sync(player.guid, ctx)

  @impl true
  def on_timer({:look, guid}, _data, ctx), do: sync(guid, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_quest_state_change(player, @quest, _new, _old, ctx), do: sync(player.guid, ctx)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(player, @quest, _index, progress, ctx) when progress >= @count,
    do: sync(player.guid, ctx)

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  defp sync(guid, ctx), do: sync(guid, Context.world_zone(ctx, guid), ctx)

  defp sync(guid, zone_id, ctx) do
    due =
      due(
        Context.quest_state(ctx, guid, @quest),
        Context.quest_objectives(ctx, guid, @quest),
        zone_id
      )

    Enum.flat_map(@spells, fn spell ->
      case {spell in due, Context.has_aura?(ctx, guid, spell)} do
        {true, false} -> [{:apply_aura, guid, spell}, {:timer, {:look, guid}, @look_again_ms}]
        {false, true} -> [{:remove_aura, guid, spell}]
        _ -> []
      end
    end)
  end
end

defmodule BezgelorWorld.Scripts.PrimalElements.LifeDrain do
  @moduledoc "Life Drain (57668) in the Chamber of Primal Life: `BezgelorWorld.Scripts.PrimalElements`."
  use BezgelorWorld.Script, spell: 57_668

  alias BezgelorWorld.Quest.KillDrops
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PrimalElements

  # QuestObjective 16273, the fourth step; its reward pane's TargetGroup 7911 is the tooltip's three creatures.
  @step 3
  @objective %{id: 16_273, count: 50}
  @drained [51_955, 51_969, 51_979]

  @impl true
  def on_cast(guid, _spell4_id, targets, ctx) do
    with true <- PrimalElements.collecting?(ctx, guid, @step),
         %{alive?: true, creature_id: id} when id in @drained <-
           Enum.find_value(targets, &Context.creature(ctx, &1)),
         [essences | _] <- KillDrops.bags(@objective, id) do
      [
        {:log, :info, "[Elements] #{guid} drains #{essences} essences of life from #{id}"},
        {:advance_objective, guid, @objective.id, essences}
      ]
    else
      _ -> :ok
    end
  end
end

defmodule BezgelorWorld.Scripts.PrimalElements.Dig do
  @moduledoc "Dig (57670) in the Chamber of Primal Earth: `BezgelorWorld.Scripts.PrimalElements`."
  use BezgelorWorld.Script, spell: 57_670

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PrimalElements

  @step 4
  @chamber 2_865
  @geode 67_434
  @beside 2.0
  # One that nobody fights goes back into the ground (designed).
  @stays_ms 60_000

  @impl true
  def on_cast(guid, _spell4_id, _targets, ctx) do
    if PrimalElements.collecting?(ctx, guid, @step) and Context.world_zone(ctx, guid) == @chamber do
      # (a tag of this shape is forgotten with its unit)
      tag = {:hazard_dug, System.unique_integer([:positive])}

      [
        {:log, :info, "[Elements] #{guid} digs up an Excavated Primal Geode"},
        {:spawn, @geode, {:around, guid, @beside}, tag: tag, loot: true},
        {:engage, {:spawned, tag}, guid},
        {:timer, {:gone, tag}, @stays_ms}
      ]
    else
      :ok
    end
  end

  @impl true
  def on_timer({:gone, tag} = name, _data, ctx) do
    live =
      for guid <- Context.spawned(ctx, tag),
          %{alive?: true} = c <- [Context.creature(ctx, guid)],
          do: c

    cond do
      live == [] -> :ok
      Enum.any?(live, & &1.in_combat?) -> [{:timer, name, @stays_ms}]
      true -> [{:despawn, {:spawned, tag}}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.PrimalElements.FireBurn do
  @moduledoc """
  The burning lava: the invisible Fire Burn units (62372, "Fire Burn - 8m - Q9016 Environment Hazard"; 62374, 15 m), 27 of
  which the captures have in the lava of the Chamber of Primal Fire, and 31 in the Terrorformer of Depravity's.

  Each has an aura in the client (72103, 72113: a circle of 8 or 15 m) that casts Fire Burn (72134, "You're on fire!") at the
  players inside every 500 ms. The damage row spares who has One With Fire or One With the Elements (Prerequisite 30688),
  and one who burns already is not lit again within its 400 ms (30699), so two circles hurt no more than one: of the
  units whose circles hold a player, the one with the lowest unit id burns them. This script is that aura: its tick runs
  only while a player is in reach.

  In the Chamber of Primal Fire it also asks what the player has earned (`PrimalElements.fireproof?/2`): the terrain map
  has a zone outside the Nursery over the chamber's north, 430 m higher, and there the server may take the two buffs off
  while the player stands in the chamber.
  """

  @burn 72_134
  @tick_ms 500
  @spared [72_079, 58_628]
  @radius %{62_372 => 8.0, 62_374 => 15.0}
  # The lava lies flat: a player on the rocks or the walkways above it does not burn (the aura's telegraphs are 3 m high).
  @height 3.0
  # The Chamber of Primal Fire (WorldZone 2861): the marker in its middle and that marker's radius (WorldLocation2).
  @chamber {2243.6, -1259.3, -7006.7}
  @chamber_radius 88.0

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PrimalElements

  # State: nil (nobody near), :burning, or :empty after one tick with nobody inside. A player who steps out and back in
  # between two looks of the engine is not announced again: only the second empty tick in a row ends the ticks.

  @doc false
  def enter(ctx), do: if(Context.state(ctx) in [:burning, :empty], do: :ok, else: tick(ctx))

  @doc false
  def tick(ctx) do
    unit = Context.owner(ctx)
    players = inside(unit, ctx)

    case {players, Context.state(ctx)} do
      {[], :burning} -> {[{:timer, :tick, @tick_ms}], :empty}
      {[], _} -> {[], nil}
      _ -> {burns(players, unit, ctx) ++ [{:timer, :tick, @tick_ms}], :burning}
    end
  end

  # As the engine's range, by the whole distance: a player who comes in high up may get down into the lava without being
  # announced again. Who is high up does not burn.
  defp inside(%{creature_id: id, position: at}, ctx),
    do: Context.players_in_range(ctx, at, @radius[id])

  defp burns(players, %{guid: own, position: {_, y, _} = there}, ctx) do
    chamber? = Context.distance(there, @chamber) <= @chamber_radius

    for %{guid: guid, position: {_, py, _} = at} = player <- players,
        abs(py - y) <= @height,
        # (who is still on the loading screen does not burn yet, as with the other hazards)
        not player.arriving?,
        not Enum.any?(@spared, &Context.has_aura?(ctx, guid, &1)),
        not (chamber? and PrimalElements.fireproof?(ctx, guid)),
        # (a burn that is over but not yet taken off does not count)
        Context.stacks(ctx, guid, @burn) == 0,
        own == burner(at, ctx),
        do: {:apply_aura, guid, @burn, :self}
  end

  # The one unit that burns a player who stands there.
  defp burner({x, y, z} = at, ctx) do
    for(
      {id, radius} <- @radius,
      guid <- Context.placed_at(ctx, id, {x, z}, radius),
      do: {guid, radius}
    )
    |> Enum.filter(fn {guid, radius} ->
      case Context.creature(ctx, guid) do
        %{position: {_, uy, _} = there} ->
          abs(uy - y) <= @height and Context.distance(there, at) <= radius

        _ ->
          false
      end
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.min(fn -> nil end)
  end

  defmodule Small do
    @moduledoc "Fire Burn, 8 m: `BezgelorWorld.Scripts.PrimalElements.FireBurn`."
    use BezgelorWorld.Script, creature: 62_372, range: 8.0
    alias BezgelorWorld.Scripts.PrimalElements.FireBurn

    @impl true
    def on_enter_range(_player, ctx), do: FireBurn.enter(ctx)
    @impl true
    def on_timer(:tick, _data, ctx), do: FireBurn.tick(ctx)
  end

  defmodule Large do
    @moduledoc "Fire Burn, 15 m: `BezgelorWorld.Scripts.PrimalElements.FireBurn`."
    use BezgelorWorld.Script, creature: 62_374, range: 15.0
    alias BezgelorWorld.Scripts.PrimalElements.FireBurn

    @impl true
    def on_enter_range(_player, ctx), do: FireBurn.enter(ctx)
    @impl true
    def on_timer(:tick, _data, ctx), do: FireBurn.tick(ctx)
  end
end
