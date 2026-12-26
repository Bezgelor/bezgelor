defmodule BezgelorWorld.Scripts.Housing.HoboTrain do
  @moduledoc """
  The Hobo Train (HousingPlugItem 304, a 1x2 plot plug; GitHub #1020). A finished plug stands its hobos, the Opened
  Containers and the Dusty Belongings in and around the cell's train (`BezgelorWorld.Housing.Plugs.prop_units/2`).
  Research: `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client tables** (reference):

    * An Opened Container (Creature2 48777) holds "Unidentified Liquor", and the train has a spell "Blind Drunk"
      (Spell4 47135: Blind for 4 s, a second after the cast).
    * The Dusty Belongings (48854) and the "Hobo Disguise" (47021: "Pretending to be a hobo.").
    * What Hubcap Willie and the drunk ones say (texts 446760 to 446765, 443028 to 443033).

  **From an archived fan database** (reference, to the metre): where the five hobos with a name and the belongings
  were, and that the other four (Smelly, Unstable, Odd and Aggressive Hobo) were seen all over the plot.

  **Designed** (docs/design/designed-values.md, "Hobo Train"): that the liquor and the disguise are what those two
  hold, that the belongings also take the disguise off, that it stays in the residence, where the four walk, and who
  says what, and when.
  Logs `[Script] HoboTrain`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @container 48_777
  @belongings 48_854
  @blind_drunk 47_135
  @disguise 47_021

  # Creature2 id => what it says.
  @lines %{
    48_764 => [446_760, 446_761, 446_762, 446_763, 446_765],
    48_773 => [443_028, 443_031],
    48_774 => [443_029, 443_033],
    48_775 => [443_028, 443_032],
    48_776 => [443_032, 443_033]
  }
  @line_ms 20_000

  # The four that walk about: Creature2 id => the points they walk between, from where they stand first (m).
  @walks %{
    48_773 => [{0.0, 0.0, 0.0}, {2.0, 0.0, 7.0}, {0.3, 0.0, 12.0}],
    48_774 => [{0.0, 0.0, 0.0}, {-1.5, 0.0, 10.0}, {-0.5, 0.0, 17.0}],
    48_775 => [{0.0, 0.0, 0.0}, {-8.0, 0.0, -1.0}, {6.0, 0.0, 1.0}],
    48_776 => [{0.0, 0.0, 0.0}, {0.5, 0.0, 14.0}]
  }
  @walk_speed 1.5
  @walk_pause_ms 8_000
  @walk_check_ms 5_000
  # A player this near hears them (m).
  @earshot 20.0

  @doc "The Spell4 ids of the liquor and of the disguise."
  def spells, do: %{liquor: @blind_drunk, disguise: @disguise}

  @doc "Each hobo's Creature2 id => the text ids of what it says."
  def lines, do: @lines

  @doc "The four hobos that walk about: Creature2 id => the points of their walks, from where they stand first."
  def walks, do: @walks

  @impl true
  def on_load(_ctx),
    do: {[{:timer, :line, @line_ms}, {:timer, :walk, @walk_check_ms}], %{walking: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @container}, kind, _ctx)
      when kind in [:activate, :plain],
      do: [{:apply_aura, player, @blind_drunk}]

  def on_activate(%{guid: player}, %{creature_id: @belongings}, kind, ctx)
      when kind in [:activate, :plain] do
    case PlugUnits.put_away(ctx, player, [@disguise]) do
      [] -> [{:apply_aura, player, @disguise}]
      off -> off
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # One of the hobos with a player in earshot says something.
  @impl true
  def on_timer(:line, _data, ctx) do
    speakers =
      for {creature_id, texts} <- @lines,
          %{guid: guid, position: at} <- Context.creatures(ctx, creature_id),
          Context.players_in_range(ctx, at, @earshot) != [],
          do: {guid, texts}

    case speakers do
      [] ->
        [{:timer, :line, @line_ms}]

      _ ->
        with(
          {guid, texts} <- Enum.random(speakers),
          do: [{:say, guid, {:text_id, Enum.random(texts)}}, {:timer, :line, @line_ms}]
        )
    end
  end

  # A hobo that came with its plug sets off on its walk.
  def on_timer(:walk, _data, ctx) do
    here =
      for {creature_id, points} <- @walks,
          %{guid: guid, position: at} <- Context.creatures(ctx, creature_id),
          do: {guid, at, points}

    walking = Context.state(ctx).walking

    walks =
      for {guid, {x, y, z}, points} <- here, guid not in walking do
        points = for {dx, dy, dz} <- points, do: {x + dx, y + dy, z + dz}

        {:patrol, guid, points,
         speed: @walk_speed, mode: :back_and_forth, pause_ms: @walk_pause_ms, ground: true}
      end

    {walks ++ [{:timer, :walk, @walk_check_ms}], %{walking: MapSet.new(here, &elem(&1, 0))}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: PlugUnits.put_away(ctx, player, [@disguise])

  def on_remove_from_map(_entity, _ctx), do: :ok
end
