defmodule BezgelorWorld.Scripts.CrashedShipCaptains do
  @moduledoc """
  The two captains who are afraid of heights: Commander Vaxul in "Saving Commander Vaxul" (Exile 8823, the Widowmaker)
  and Captain Sabes in "Saving Captain Sabes" (Dominion 8539, the Fist of Azrion). A recording of the live game shows
  Vaxul (https://www.youtube.com/watch?v=O73R1erF2sA&t=943):

    * he cowers at the door of the upper deck and complains about the height (LocalizedText 431018, 319215) to a player
      whose quest is on;
    * talked to, he goes from the player's view and stands upright in the same place, the ship's own second Creature2 row
      of him (47032), with a line (430952); 4 s later he runs to the rail along the client's path (Spline2 16024, whose
      first node waits 4 s) and stays there;
    * on the lower deck, once the player has talked to him (47030), he runs off along Spline2 16025.

  Sabes is his twin: the rows are there (41894, 42431), the paths (15880, 15885) and the lines (389997, 390002, 389831).
  Everything of his is mirrored, a guess. The copies are for that player alone. Designed: how often he complains, his
  pace, and when the copies go (docs/design/designed-values.md, "Aboard the crashed ships").
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @accepted 1
  @speed 4.7
  @waits_ms 4_000
  @near 12.0
  @complains_ms 8_000
  # He cowers until talked to: the client's emote "cower" (Emotes 239) held as his StandState.
  @emote_state 7
  @cower 239
  @upper_stays_ms 120_000
  @lower_gone_ms 1_000

  @captains %{
    8823 => %{
      waits: 40_731,
      stands: 47_032,
      lower: 47_030,
      runs: 47_030,
      at: {2025.2, -1425.9, -4159.1},
      # The same creature stands at the helm of the main deck too, for "Blaze of Glory" (8099).
      helm: {1906.1, -1530.4, -4187.4},
      complaints: [431_018, 319_215],
      line: 430_952,
      upper: [
        {2022.2, -1426.45, -4159.06},
        {2018.34, -1426.45, -4159.28},
        {2014.55, -1426.23, -4164.92},
        {2009.13, -1426.23, -4165.67},
        {2003.52, -1426.33, -4164.07},
        {1996.43, -1426.62, -4164.64},
        {1988.08, -1427.3, -4168.97}
      ],
      lower_at: {1995.5, -1530.1, -4154.0},
      off: [
        {1990.07, -1530.79, -4154.33},
        {1985.78, -1530.79, -4148.74},
        {1975.57, -1531.84, -4147.69},
        {1971.43, -1534.34, -4147.23},
        {1964.46, -1535.83, -4146.72},
        {1954.95, -1536.29, -4141.19},
        {1945.81, -1536.29, -4141.51}
      ]
    },
    8539 => %{
      waits: 37_790,
      stands: 41_894,
      lower: 42_418,
      runs: 42_431,
      at: {1533.2, -1426.4, -4157.8},
      helm: nil,
      complaints: [389_997, 390_002],
      line: 389_831,
      upper: [
        {1533.24, -1426.45, -4157.71},
        {1528.52, -1426.45, -4161.06},
        {1521.68, -1426.62, -4165.87},
        {1514.12, -1426.62, -4170.26},
        {1504.42, -1426.62, -4170.51},
        {1495.91, -1427.3, -4172.39}
      ],
      lower_at: {1486.6, -1530.8, -4152.1},
      off: [
        {1476.53, -1531.79, -4150.19},
        {1470.67, -1534.34, -4147.13},
        {1458.59, -1536.29, -4146.27},
        {1446.25, -1536.29, -4153.2}
      ]
    }
  }
  @quests Map.keys(@captains)
  # QuestState: accepted, achieved (every step done) and completed.
  @taken [1, 2, 3]

  @doc "The captains by quest."
  def captains, do: @captains

  @doc "How long he stands upright before he runs (ms)."
  def waits_ms, do: @waits_ms

  @impl true
  def on_load(_ctx), do: [{:timer, :cower, 1_000, nil}, {:timer, :complain, @complains_ms, nil}]

  @impl true
  def on_timer(:cower, _data, ctx) do
    for {_quest, c} <- @captains, do: {:stand_state, units(ctx, c.waits, c.at), @emote_state, @cower, :held}
  end

  def on_timer(:complain, _data, ctx) do
    said =
      for {quest, captain} <- @captains,
          Enum.any?(Context.players_in_range(ctx, captain.at, @near), &waiting?(ctx, &1, quest)),
          [unit] <- [units(ctx, captain.waits, captain.at)],
          do: {:say, unit, {:text_id, Enum.random(captain.complaints)}}

    said ++ [{:timer, :complain, @complains_ms, nil}]
  end

  def on_timer({:run, tag, _n}, {[to | rest], from, n}, _ctx) do
    ms = round(Context.distance(from, to) / @speed * 1_000)
    [{:move_to, {:spawned, tag}, to, @speed}] ++ next(tag, rest, to, n + 1, ms)
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: guid}, quest, 0, done, ctx) when quest in @quests and done > 0 do
    c = @captains[quest]
    tag = {:upper, guid}

    [
      {:despawn, {:spawned, tag}},
      {:hide_from, guid, units(ctx, c.waits, c.at)},
      {:show_to, guid, at_helm(ctx, c)},
      {:spawn, c.stands, c.at, %{tag: tag, only_for: guid, keep_height: true, yaw: yaw(c.at, hd(c.upper))}},
      {:say, {:spawned, tag}, {:text_id, c.line}},
      {:timer, {:run, tag, 0}, @waits_ms, {c.upper, c.at, 0}},
      {:timer, {:gone, tag}, @upper_stays_ms, nil}
    ]
  end

  def on_objective_update(%{guid: guid}, quest, 3, done, ctx) when quest in @quests and done > 0 do
    c = @captains[quest]
    tag = {:lower, guid}

    [
      {:hide_from, guid, units(ctx, c.lower, c.lower_at)},
      {:spawn, c.runs, c.lower_at, %{tag: tag, only_for: guid, keep_height: true, yaw: yaw(c.lower_at, hd(c.off))}},
      {:timer, {:run, tag, 0}, 1, {c.off, c.lower_at, 0}},
      {:timer, {:gone, tag}, run_ms([c.lower_at | c.off]) + @lower_gone_ms, nil}
    ]
  end

  def on_objective_update(_player, _quest, _index, _done, _ctx), do: :ok

  # He is to be found on the upper deck: talking to the one at the helm would do the step from there.
  @impl true
  def on_quest_state_change(%{guid: guid}, quest, @accepted, old, ctx) when quest in @quests and old not in @taken,
    do: [{:hide_from, guid, at_helm(ctx, @captains[quest])}]

  # Dropped: the captains are where they were, for the next time. (A quest a call offers is Mentioned then, not gone.)
  def on_quest_state_change(%{guid: guid}, quest, new, old, ctx)
      when quest in @quests and old in @taken and new not in @taken do
    c = @captains[quest]

    [
      {:despawn, {:spawned, {:upper, guid}}},
      {:show_to, guid, units(ctx, c.waits, c.at)},
      {:show_to, guid, units(ctx, c.lower, c.lower_at)},
      {:show_to, guid, at_helm(ctx, c)}
    ]
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Back in the world with the first step open.
  @impl true
  def on_add_to_map(%{type: :player} = player, ctx) do
    for {quest, c} <- @captains, waiting?(ctx, player, quest), do: {:hide_from, player.guid, at_helm(ctx, c)}
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, _ctx),
    do: [{:despawn, {:spawned, {:upper, guid}}}, {:despawn, {:spawned, {:lower, guid}}}]

  defp next(_tag, [], _at, _n, _ms), do: []
  defp next(tag, rest, at, n, ms), do: [{:timer, {:run, tag, n}, ms, {rest, at, n}}]

  defp waiting?(ctx, %{guid: guid}, quest),
    do:
      Context.quest_state(ctx, guid, quest) == @accepted and
        match?([0 | _], Context.quest_objectives(ctx, guid, quest))

  defp at_helm(_ctx, %{helm: nil}), do: []
  defp at_helm(ctx, c), do: units(ctx, c.waits, c.helm)

  defp units(ctx, creature, at),
    do: for(u <- Context.creatures_in_range(ctx, at, 5.0), u.creature_id == creature, do: u.guid)

  defp run_ms(points) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] -> Context.distance(a, b) / @speed * 1_000 end)
    |> Enum.sum()
    |> round()
  end

  defp yaw({x, _, z}, {tx, _, tz}), do: :math.atan2(x - tx, z - tz)
end
