defmodule BezgelorWorld.Scripts.PathHoldout.Burrows do
  @moduledoc """
  The burrows of a WhackAMole holdout ("Burrowed Menace" 1572, and its twin 1570), as the run
  (`BezgelorWorld.Scripts.PathHoldout`) has them. The functions take the run's state and give actions and the state.

  Where the plan has `burrows`, a wave does not come in from a side: a flare goes up from the beacon, and burrows stand at
  as many of the client's points, drawn anew for each wave. Each casts (`cast`, a bar over its name) for `hatch_ms`; then it
  is gone, and one attacker of the wave stands in its place. A burrow that is killed before lets nobody out and counts as
  beaten, so a wave can be over, and the holdout won, without an attacker: both recordings of 1572 show it, and the one of a
  single player ends so, its last burrow dead and no boss seen.

  How many: a wave's `draw` for each player who takes part, each with one of the wave's kinds, drawn by chance; the boss's wave
  has one, with the boss. The recordings have 2, 3, 3, 3 and 1 for one player, and 2 and 3 for each of four in the first two waves.
  """

  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Script.Context

  # How long the flare burns in the air (ms, both recordings: up, a burst, dark some 3 s after it went up).
  @flare_ms 4_000
  # It stands where it is and strikes at nobody; everyone who hit it has a share in its kill.
  @flags %{passive: true, never_fights: true, stationary: true, shared_kill: true}

  @doc "Do its waves come out of burrows?"
  def dug?(plan), do: Map.get(plan, :burrows) != nil

  @doc "The creatures inside a wave's burrows, one for each burrow, for `players` who take part."
  @spec inside(map(), non_neg_integer(), non_neg_integer()) :: [pos_integer()]
  def inside(plan, row, players) do
    kinds = Holdout.wave_creatures(plan, row)

    count =
      case Enum.at(plan.waves, row) do
        %{draw: draw} when is_integer(draw) -> draw * max(players, 1)
        _ -> length(kinds)
      end

    if Holdout.boss_wave?(plan, row) or kinds == [],
      do: kinds,
      else: for(_ <- 1..min(count, length(plan.burrows.places))//1, do: Enum.random(kinds))
  end

  @doc """
  The wave's burrows come up with `creatures` in them, and the flare goes up. Each is still to come for its wave
  (`coming` of the state) until it opens or dies.
  """
  def open(%{plan: %{burrows: b}} = s, creatures) do
    burrows =
      for {{creature, at}, i} <- creatures |> Enum.zip(Enum.shuffle(b.places)) |> Enum.with_index(),
          into: %{},
          do: {{:burrow, s.wave, i}, %{creature: creature, at: at}}

    actions =
      for {tag, %{at: at}} <- burrows,
          action <- [
            {:spawn, b.creature_id, at, own_level(%{tag: tag, floor: elem(at, 1)}, b.creature_id)},
            {:set_flags, {:spawned, tag}, @flags},
            {:cast, {:spawned, tag}, b.cast, {:spawned, tag}}
          ],
          do: action

    # (entity type 10, Simple: its Creature2 CreationTypeEnum)
    flare = [
      {:spawn, b.flare, s.position, own_level(%{tag: :flare, entity_type: 10, keep_height: true}, b.flare)},
      {:timer, :flare_out, Holdout.scale(@flare_ms)}
    ]

    {flare ++ actions ++ [{:timer, {:hatch, s.wave}, Holdout.scale(b.hatch_ms)}],
     %{s | burrows: Map.merge(s.burrows, burrows), coming: s.coming + map_size(burrows)}}
  end

  @doc "The burrows of a wave open: `{actions, creatures that come out with their places, state}`. The killed ones go too."
  def hatch(s, wave, ctx) do
    {opening, left} = Enum.split_with(s.burrows, &match?({{:burrow, ^wave, _}, _}, &1))
    out = for {_tag, %{creature: creature, at: at}} <- opening, do: {creature, at}
    {gone(wave, s.plan, ctx), out, %{s | burrows: Map.new(left), coming: s.coming - length(opening)}}
  end

  @doc "A burrow is dead: nobody comes out of it. The state without it, or nil when the unit is none."
  def closed(%{burrows: burrows} = s, guid, ctx) do
    case Enum.find(burrows, fn {tag, _} -> guid in Context.spawned(ctx, tag) end) do
      {tag, _} -> %{s | burrows: Map.delete(burrows, tag), coming: s.coming - 1}
      nil -> nil
    end
  end

  # (a run's state in a test of another holdout need not have them)
  def closed(_s, _guid, _ctx), do: nil

  @doc "The flare is out."
  def flare_out, do: [{:despawn, {:spawned, :flare}}]

  @doc "The end: burrows and flare go."
  def clean_up(%{plan: plan, wave: wave}, ctx),
    do: if(dug?(plan), do: flare_out() ++ Enum.flat_map(0..wave, &gone(&1, plan, ctx)), else: [])

  # The wave's burrows, the killed ones too: the recordings show their mounds until the others open.
  defp gone(wave, %{burrows: %{places: places}}, ctx) do
    for i <- 0..(length(places) - 1)//1,
        tag = {:burrow, wave, i},
        Context.spawned(ctx, tag) != [],
        action <- [{:stop_casting, {:spawned, tag}}, {:despawn, {:spawned, tag}}],
        do: action
  end

  defp own_level(opts, creature_id) do
    case CreatureProperties.level(creature_id) do
      nil -> opts
      level -> Map.put(opts, :level, level)
    end
  end
end
