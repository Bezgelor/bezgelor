defmodule BezgelorWorld.Zone.CreatureTalks do
  @moduledoc """
  Two people who stand facing each other talk in turns: one gestures, and as the gesture ends the other answers
  (`BezgelorCore.AmbientEmotes.exchange/3`, played by `Zone.Creatures`). Before, each gestured whenever its own time came.

  Who they are is worked out once, when a zone has loaded its creatures (`mark/1`): two whose ambient emotes
  (`BezgelorData.AmbientEmotes`) are mostly what people do while they talk, who stand (no route, no walks, no rest cycle, no
  script, no quest scene, no staged fight), within 6.5 m of each other and no more than 2 m higher or lower, each facing
  the other within 40 degrees, and not enemies. The nearest pair first; nobody is in two. These are the bounds by which
  `tools/ambient_gestures` tells who stands in a talk.

  A pair has one gap, the mean of the two: they gesture no more often than each alone would. Two whose gaps are more than
  twice apart stay as they are, for the slow one (a miner whose pickaxe goes away for each gesture) would be hurried.

  When one of the two is hidden from everybody (somebody of a live event, say), the other gestures half as often: the turns that
  the hidden one opens pass unseen. No such pair was found in the captures.

  That people gesture is recorded for some of them; that they take turns is ours (docs/design/designed-values.md).
  """

  alias BezgelorCore.{AI, AmbientEmotes}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Zone.{CreatureCombat, CreatureRest, Creatures, Sparring}

  @reach 6.5
  @level 2.0
  @facing 40 * :math.pi() / 180
  @most_apart 2
  # One that was moved this much farther than the reach has left the talk.
  @drift 2.0
  @cell 10

  @typedoc "Whom it talks with, their common gap, and whether the gestures of both are ours (then they are chosen by turn)."
  @type talk :: %{with: non_neg_integer(), gap: pos_integer(), ours?: boolean()}

  @doc "The zone's creatures, each one that talks with somebody marked with its `t:talk/0` (`:talk`)."
  @spec mark(Creatures.t()) :: Creatures.t()
  def mark(%Creatures{} = cs) do
    for {a, b} <- cs |> Creatures.list() |> Enum.flat_map(&List.wrap(person(&1))) |> pairs(),
        {one, other} <- [{a, b}, {b, a}],
        reduce: cs do
      cs -> Creatures.update(cs, one.guid, &Map.put(&1, :talk, talk(one, other)))
    end
  end

  defp talk(%{entry: mine}, %{guid: other, entry: theirs}) do
    %{
      with: other,
      gap: div(mine.gap_ms + theirs.gap_ms, 2),
      ours?: Map.has_key?(mine, :within) and Map.has_key?(theirs, :within)
    }
  end

  @doc "Are the two still where they can talk?"
  @spec near?(map(), map()) :: boolean()
  def near?(a, b), do: AI.distance(a.entity.position, b.entity.position) <= @reach + @drift

  @doc "The gestures for this turn: chosen by it when those of both are ours. Recorded ones stay as they were recorded."
  @spec part(AmbientEmotes.entry(), talk(), :opens | :answers) :: AmbientEmotes.entry()
  def part(entry, %{ours?: true}, turn), do: AmbientEmotes.part(entry, turn)
  def part(entry, _talk, _turn), do: entry

  defp person(%{ai: %{state: :idle, patrol_enabled: false}} = c) do
    with %{} = entry <- BezgelorData.AmbientEmotes.get(c.entity.creature_id),
         true <- AmbientEmotes.talks?(entry),
         true <- stays?(c) do
      {yaw, _, _} = c.entity.rotation
      {faction, _} = ServerEntityCreate.creature_factions(c)

      %{
        guid: c.entity.guid,
        position: c.entity.position,
        yaw: yaw / 1,
        entry: entry,
        faction: faction
      }
    else
      _ -> nil
    end
  end

  defp person(_c), do: nil

  @doc "Does it stand where it is: an ordinary creature with no walks, rest cycle, script, quest scene, or staged fight?"
  @spec stays?(map()) :: boolean()
  def stays?(c) do
    ((Map.get(c, :spawn_def) || %{})[:entity_type] || 0) == 0 and
      not Enum.any?([:wander, :spar_partner, :script_flags], &Map.has_key?(c, &1)) and
      not c.ai.wander_enabled and not CreatureRest.rests?(c) and
      not CreatureCombat.scene_creature?(c)
  end

  defp pairs(people) do
    grid = Enum.group_by(people, &cell(&1.position))

    found =
      for a <- people,
          {cx, cz} = cell(a.position),
          dx <- -1..1,
          dz <- -1..1,
          b <- Map.get(grid, {cx + dx, cz + dz}, []),
          a.guid < b.guid and talk?(a, b),
          do: {AI.distance(a.position, b.position), a, b}

    {pairs, _taken} =
      found
      |> Enum.sort_by(fn {distance, a, b} -> {distance, a.guid, b.guid} end)
      |> Enum.reduce({[], MapSet.new()}, fn {_distance, a, b}, {pairs, taken} ->
        if a.guid in taken or b.guid in taken,
          do: {pairs, taken},
          else: {[{a, b} | pairs], taken |> MapSet.put(a.guid) |> MapSet.put(b.guid)}
      end)

    pairs
  end

  defp talk?(%{position: {_, ay, _}} = a, %{position: {_, by, _}} = b) do
    {short, long} = Enum.min_max([a.entry.gap_ms, b.entry.gap_ms])

    AI.distance(a.position, b.position) <= @reach and abs(ay - by) <= @level and
      long <= @most_apart * short and
      Sparring.facing?(a, b, @facing) and Sparring.facing?(b, a, @facing) and not enemies?(a, b)
  end

  defp enemies?(%{faction: a}, %{faction: b}) when is_integer(a) and is_integer(b),
    do:
      Faction.client_disposition(a, b) == :hostile or
        Faction.client_disposition(b, a) == :hostile

  defp enemies?(_a, _b), do: false

  defp cell({x, _y, z}), do: {floor(x / @cell), floor(z / @cell)}
end
