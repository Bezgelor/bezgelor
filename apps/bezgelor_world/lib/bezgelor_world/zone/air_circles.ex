defmodule BezgelorWorld.Zone.AirCircles do
  @moduledoc """
  Air for a swimmer beside a unit that gives it: the Tanks of Compressed Air (17014) on the bottom of Coldwater Gulch
  (Algoroc, "Bots Can't Swim" 4528, GitHub #3466).

  Such a unit carries "Breathable Air Bubbles" (Spell4 80551) for as long as it stands: a circle of 5 m that every client is
  shown with the unit (`BezgelorData.StandingAuras`). Its row takes 0.8 off BreathDecay (UnitProperty2 125, 0.8 a second),
  so a swimmer in the circle loses no breath and the meter fills (`BezgelorWorld.Zone.Breath`).

  Two recordings of the live game show what the circle does (https://www.youtube.com/watch?v=VULJ704FuK4&t=1475,
  https://www.youtube.com/watch?v=46Jcn6LOS1M&t=3950): at every entry the buff's icon and a panel, "Swimming near the
  bubbles allows you to replenish your breath.", for 5 s; outside it the icon is gone again.

  `tick/3` looks at swimmers and at players who still have a circle's air, and among the creatures only at the units that
  give it. A player is in one circle at a time. The unit casts one tick of its aura on a swimmer who is in its circle without
  its buff (`BezgelorWorld.Spell.Caster`, `aura_tick_of` with `aura_takes`),
  and what it left on them is taken off as they leave, come out of the water or die, or as the unit goes.
  """

  alias BezgelorCore.AI
  alias BezgelorData.{StandingAuras, Store}
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Zone.Creatures

  # Creature2 id => the LocalizedText its circle shows at an entry. No StoryPanel row has the text.
  @units %{17_014 => 687_765}
  @panel_ms 5_000

  # Half a player's hit radius, as the cast's telegraph counts it (`BezgelorCore.Telegraph.inside?/3`).
  @player_reach 0.5

  @type ops :: %{
          cast: (map(), non_neg_integer(), map() -> map()),
          remove: (map(), non_neg_integer(), pos_integer() -> map()),
          show: (map(), non_neg_integer(), struct() -> any())
        }

  @doc "The Creature2 ids that give air."
  @spec units() :: [pos_integer()]
  def units, do: Map.keys(@units)

  @doc """
  Who came into a circle of air, and who left one. `ops`: `cast.(state, unit, request)`, `remove.(state, player, cast_id)`
  and `show.(state, player, packet)`.
  """
  @spec tick(map(), integer(), ops()) :: map()
  def tick(state, now, ops) do
    units = standing_units(state.zone_creatures, now)

    {state, entries} =
      Enum.reduce(state.player_info, {state, []}, fn
        {guid, %{swim: _} = info}, acc ->
          look(acc, guid, info, unit_round(units, state, guid, info), ops)

        {guid, %{air: _} = info}, acc ->
          look(acc, guid, info, nil, ops)

        _, acc ->
          acc
      end)

    entries
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(state, fn {{unit, creature_id}, guids}, state ->
      ops.cast.(state, unit, %{
        spell4_id: StandingAuras.get(creature_id),
        target_id: unit,
        user_initiated: false,
        aura_tick_of: StandingAuras.cast_id(unit),
        aura_takes: guids
      })
    end)
  end

  defp look({state, entries}, guid, info, found, ops) do
    held = Map.get(info, :air)

    cond do
      held == found and (found == nil or buffed?(info, found)) ->
        {state, entries}

      # Still in it, but the buff did not land or was taken off: again, without the panel.
      held == found ->
        {state, [{found, guid} | entries]}

      true ->
        state = if held, do: leave(state, guid, held, ops), else: state

        if found,
          do: {enter(state, guid, found, ops), [{found, guid} | entries]},
          else: {state, entries}
    end
  end

  defp buffed?(info, {unit, _creature_id}) do
    cast = StandingAuras.cast_id(unit)
    Enum.any?(Map.get(info, :auras) || %{}, fn {_id, aura} -> Map.get(aura, :cast_id) == cast end)
  end

  defp enter(state, guid, {_unit, creature_id} = found, ops) do
    panel =
      ServerStoryPanelCustomShow.new(:default, Map.fetch!(@units, creature_id),
        duration_ms: @panel_ms
      )

    ops.show.(state, guid, panel)
    put_in(state.player_info[guid][:air], found)
  end

  defp leave(state, guid, {unit, _creature_id}, ops) do
    state = update_in(state.player_info[guid], &Map.delete(&1, :air))
    ops.remove.(state, guid, StandingAuras.cast_id(unit))
  end

  # The units of the zone that give air and stand, by the index the zone keeps of its creatures.
  defp standing_units(creatures, now) do
    by_creature = Creatures.units_by_creature(creatures)

    for id <- units(),
        {guid, _} <- Map.get(by_creature, id, %{}),
        %{} = unit <- [Creatures.get(creatures, guid, now)],
        not AI.dead?(unit.ai) and not Map.get(unit, :despawned, false),
        do: unit
  end

  # The unit whose circle the player is in: the one they are in already, else the nearest.
  defp unit_round([], _state, _guid, _info), do: nil

  defp unit_round(units, state, guid, info) do
    case Map.get(state.entities, guid) do
      %{health: health, position: {_, _, _} = at} when is_integer(health) and health > 0 ->
        units
        |> Enum.filter(&in_circle?(&1, at))
        |> Enum.map(&{distance(&1.entity.position, at), {&1.entity.guid, creature_id(&1)}})
        |> Enum.min_by(fn {metres, unit} -> {unit != Map.get(info, :air), metres} end, fn ->
          {nil, nil}
        end)
        |> elem(1)

      _ ->
        nil
    end
  end

  # As high over and under the unit as the circle is wide (designed: the recordings show nobody leave it upwards).
  defp in_circle?(%{entity: %{position: {_, uy, _} = unit}} = creature, {_, y, _} = at) do
    radius = radius(creature_id(creature))
    distance(unit, at) <= radius + @player_reach and abs(y - uy) <= radius
  end

  defp radius(creature_id) do
    case Store.get_spell4_telegraphs(StandingAuras.get(creature_id)) do
      [%{param00: metres} | _] -> metres
      _ -> 0.0
    end
  end

  defp creature_id(%{entity: %{creature_id: id}}), do: id

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
