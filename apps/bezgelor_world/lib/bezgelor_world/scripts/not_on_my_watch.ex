defmodule BezgelorWorld.Scripts.NotOnMyWatch do
  @moduledoc """
  "Not On My Watch" (Quest2 8057, Exile, Southern Grimvault; GitHub #2528): the player helps Injured Troopers up at a
  crash site and leads them, one at a time, to the E-Med Station. The step retail's server script ran: its
  QuestObjective 14577 is an EnterArea at the station with a count of 10, which the general rules gave to a player
  who stood there alone.

  From the client tables:

    * **The talk.** The hidden QuestObjective 14578 (TalkToTargetGroup, the injured) is what makes the client offer
      "Talk to Injured Trooper"; the client stops offering it once that step is done, so it stays open until the
      quest is.
    * **One at a time.** Spell4 66473 "Lead Injured Trooper - Q8057" ("You have an injured trooper following you. Lead
      the injured trooper back to the E-Med Station."); the injured's own condition (Creature2
      `prerequisiteIdAnimState`: Prerequisite 28135) wants a player without it, and the quest's first step (14576) still
      open. The Dominion's is 28122, with Spell4 66456 and step 14204.
    * **The beds.** Healing Trooper (Creature2 49327, 49330, 49332), and nine WorldLocation2 rows on the station's beds.
    * **The ring** about the station: Creature2 58609 "Med Station - Q7667/8057".
    * **The attacker:** Hunting Cankertail, Creature2 50691 (its description names the Dominion twin, 7667).

  From a recording of retail (docs/design/designed-values.md, Quests): the trooper is up within half a second of the
  talk, says a line and runs after the player at one steady pace, however far a mounted player gets ahead; the step
  counts when the trooper is at the station, not the player; the beds, empty before, fill; the ring stands while the
  quest is open. "Help Injured Troopers up" (14576) is done with the last of them.

  The injured of the crash site are the world's: a led one leaves its player's view and a copy for that player alone
  takes its place, so that nobody waits for a trooper another player leads. The follower is not a companion that keeps
  up with its player (a vanity pet's rule, `BezgelorWorld.Zone.VanityPets`): it is left behind and comes later.

  The Dominion's "Not On My Watch" (Quest2 7667, GitHub #1159) is the same quest at the Radiant Med Outpost: Injured
  Soldiers, Spell4 66456, Healing Soldiers, WorldLocation2 39005 to 39013. Its recording shows the talk alone (the soldier
  is up within half a second and says a line); the rest is mirrored from the Exile one, a guess.
  """
  use BezgelorWorld.Script,
    map: 1061,
    objectives: [14_576, 14_577, 14_578, 14_204, 14_205, 14_376]

  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context

  @world 1061

  # LocalizedText: "I'm hurtin' badly...", "Get me outta here!", "Something is hunting us."
  @trooper_lines [477_966, 477_995, 477_998]

  # "Get me out of here."; and "Get me back for repair.", a Mechari's.
  @soldier_lines [477_268]
  @mechari_lines [477_280]

  @missions [
    %{
      quest: 8057,
      help: 14_576,
      lead: 14_577,
      # The index of the lead step in the quest's progress.
      index: 1,
      count: 10,
      aura: 66_473,
      # Injured => the same one in a bed.
      injured: %{40_727 => 49_327, 40_728 => 49_330, 40_729 => 49_332},
      lines: %{40_727 => @trooper_lines, 40_728 => @trooper_lines, 40_729 => @trooper_lines},
      # WorldLocation2 32588, the step's marker.
      station: {649.49, -944.34, 439.12},
      # The middle of the beds.
      ring: {662.8, -944.2, 439.0},
      # WorldLocation2 39263 to 39271: place and yaw.
      beds: [
        {{654.0, -943.61, 442.84}, 0.0},
        {{653.89, -943.61, 446.03}, 0.0},
        {{660.19, -943.61, 445.58}, 1.58},
        {{664.17, -943.61, 445.37}, 1.63},
        {{667.85, -943.13, 445.43}, -1.56},
        {{671.6, -943.61, 445.35}, -1.8},
        {{664.97, -943.61, 432.04}, 1.47},
        {{668.34, -943.61, 432.12}, 1.75},
        {{671.48, -943.61, 432.25}, -1.67}
      ]
    },
    # The Dominion twin: "Not On My Watch" 7667, the Radiant Med Outpost.
    %{
      quest: 7667,
      help: 14_204,
      lead: 14_205,
      index: 1,
      count: 10,
      aura: 66_456,
      injured: %{38_065 => 48_722, 38_176 => 48_726, 38_178 => 48_727},
      lines: %{38_065 => @soldier_lines, 38_176 => @mechari_lines, 38_178 => @soldier_lines},
      # WorldLocation2 30725, the step's marker.
      station: {3124.97, -968.22, 720.2},
      ring: {3128.6, -968.1, 709.6},
      # WorldLocation2 39005 to 39013.
      beds: [
        {{3121.33, -967.41, 712.0}, 3.07},
        {{3123.49, -966.94, 709.02}, 3.42},
        {{3126.04, -967.35, 706.32}, -0.08},
        {{3128.48, -967.31, 703.16}, 3.27},
        {{3131.35, -967.34, 720.58}, 3.68},
        {{3133.58, -967.36, 718.39}, 0.46},
        {{3135.81, -967.34, 715.85}, -1.63},
        {{3132.12, -967.32, 698.5}, -0.12},
        {{3134.49, -967.35, 700.6}, 2.15}
      ]
    }
  ]

  @accepted 1
  @achieved 2
  @ring_unit 58_609
  @ring_type 10
  @cankertail 50_691
  # The one level of the patients' and the Cankertail's Creature2 rows; the ring's is 1.
  @level 46

  # Measured on the recording: 5, 11.5 and 16.5 s from the talk to the count, for spawns 51, 104 and 148 m away.
  @speed 9.0
  # The radius of the Dominion station's marker (WorldLocation2 30725, 9.02 m); the Exile one's is a point.
  @station_reach 9.0

  # The farthest bed is 11.7 m from the middle of them, and a led one stands up to 5 m from its player.
  @beds_reach 17.0

  # Designed.
  @follow_ms 500
  @follow_distance 3.0
  @slack 2.0
  @lost_m 150.0
  @back_ms 60_000
  @hunted_ms 1_500
  @hunter_ahead 30.0
  @hunter_fixate_ms 15_000
  @hunter_leash 60.0
  # The led one's way: a point each 4 m, 32 m at most; and how high over the ground a jump takes a player.
  @way_step 4.0
  @way_points 8
  @jump 4.0

  @inert %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  @doc "How near the step's marker (metres) a led one is delivered; it is also within 17 m of the middle of the beds."
  def station_reach, do: @station_reach

  @doc "The quests of this script, one record each."
  def missions, do: @missions

  @impl true
  def on_load(_ctx), do: {[], %{}}

  # -- a talk with one of the injured ----------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{guid: unit, creature_id: creature_id}, :interact, ctx) do
    with %{} = mission <- Enum.find(@missions, &Map.has_key?(&1.injured, creature_id)),
         true <- open?(ctx, player, mission),
         nil <- runs(ctx)[player],
         %{alive?: true} = injured <- Context.creature(ctx, unit),
         false <- Context.hidden_from?(ctx, player, unit) do
      led = {:led, player}

      actions = [
        {:cancel_timer, {:back, player, unit}},
        {:hide_from, player, unit},
        {:spawn, creature_id, injured.position,
         only_for: player, tag: led, yaw: elem(injured.rotation, 0), level: injured.level},
        {:set_health, {:spawned, led}, injured.health},
        {:set_flags, {:spawned, led}, @inert},
        {:apply_aura, player, mission.aura},
        {:say, {:spawned, led}, {:line, Enum.random(mission.lines[creature_id])}},
        {:timer, {:follow, player}, @follow_ms},
        {:timer, {:hunted, player}, @hunted_ms}
      ]

      {actions,
       Map.put(runs(ctx), player, %{mission: mission, unit: unit, creature_id: creature_id})}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- the way ---------------------------------------------------------------------------------------

  @impl true
  def on_timer({:follow, player}, _data, ctx) do
    with %{mission: mission} = run <- runs(ctx)[player],
         [led] <- Context.spawned(ctx, {:led, player}),
         %{position: at} <- Context.creature(ctx, led),
         %{position: to} <- Context.player(ctx, player) do
      cond do
        delivered?(at, mission) -> deliver(ctx, player, run)
        Context.distance(at, to) > @lost_m -> let_go(ctx, player)
        true -> follow(led, at, to) ++ [{:timer, {:follow, player}, @follow_ms}]
      end
    else
      _ -> let_go(ctx, player)
    end
  end

  # The scrab that hunts them comes from the station's side. A creature's own AI fights players only, so it goes for
  # the one who leads.
  def on_timer({:hunted, player}, _data, ctx) do
    with %{mission: %{station: station}} <- runs(ctx)[player],
         [led] <- Context.spawned(ctx, {:led, player}),
         %{position: at} <- Context.creature(ctx, led),
         far when far > @hunter_ahead + @station_reach <- Context.distance(at, station) do
      hunter = {:hunter, player}

      [
        {:spawn, @cankertail, on_terrain(toward(at, station, @hunter_ahead / far)),
         tag: hunter, ground: true, level: @level},
        {:set_leash, {:spawned, hunter}, @hunter_leash},
        {:engage, {:spawned, hunter}, player},
        {:fixate, {:spawned, hunter}, player, @hunter_fixate_ms}
      ]
    else
      _ -> :ok
    end
  end

  # The crash site's own unit is there again for who led it away.
  def on_timer({:back, player, unit}, _data, _ctx), do: [{:show_to, player, unit}]
  def on_timer(_name, _data, _ctx), do: :ok

  # -- the player's quest ----------------------------------------------------------------------------

  @impl true
  def on_quest_state_change(%{guid: player}, quest_id, new, _old, ctx) do
    case Enum.find(@missions, &(&1.quest == quest_id)) do
      nil ->
        :ok

      mission when new == @accepted ->
        station(ctx, player, mission)

      # (the patients stay in their beds)
      _mission when new == @achieved ->
        {actions, runs} = let_go(ctx, player)
        {actions ++ despawn(ctx, {:ring, player}), runs}

      _mission ->
        {actions, runs} = let_go(ctx, player)
        {actions ++ despawn(ctx, {:ring, player}) ++ despawn(ctx, {:bed, player}), runs}
    end
  end

  # A player who comes in with the quest open finds the ring, and as many patients in the beds as the step counts.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    Enum.flat_map(@missions, fn mission ->
      left_over =
        if runs(ctx)[player] == nil and Context.has_aura?(ctx, player, mission.aura),
          do: [{:remove_aura, player, mission.aura}],
          else: []

      if Context.quest_state(ctx, player, mission.quest) == @accepted,
        do: left_over ++ station(ctx, player, mission),
        else: left_over
    end)
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    {actions, runs} = let_go(ctx, player)
    {actions ++ despawn(ctx, {:ring, player}) ++ despawn(ctx, {:bed, player}), runs}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, guid: player}, _killer, ctx), do: let_go(ctx, player)
  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # -- helpers ---------------------------------------------------------------------------------------

  defp runs(ctx), do: state(ctx) || %{}

  defp open?(ctx, player, mission) do
    Context.quest_state(ctx, player, mission.quest) == @accepted and
      delivered(ctx, player, mission) < mission.count
  end

  defp delivered(ctx, player, mission),
    do: Enum.at(Context.quest_objectives(ctx, player, mission.quest) || [], mission.index, 0)

  # The ring, and as many patients in the beds as the step counts.
  defp station(ctx, player, mission) do
    ring =
      if Context.spawned(ctx, {:ring, player}) == [],
        do: [
          {:spawn, @ring_unit, mission.ring,
           only_for: player, tag: {:ring, player}, entity_type: @ring_type, level: 1}
        ],
        else: []

    patients = mission.injured |> Map.values() |> Enum.sort()

    beds =
      if Context.spawned(ctx, {:bed, player}) == [],
        do:
          for(
            n <- 0..(delivered(ctx, player, mission) - 1)//1,
            action <- bed(player, mission, n, Enum.at(patients, rem(n, length(patients)))),
            do: action
          ),
        else: []

    ring ++ beds
  end

  # Nine beds: the last delivered finds none free.
  defp bed(player, mission, n, patient) do
    case Enum.at(mission.beds, n) do
      nil ->
        []

      {at, yaw} ->
        [
          {:spawn, patient, at,
           only_for: player, tag: {:bed, player}, yaw: yaw, keep_height: true, level: @level}
        ]
    end
  end

  defp deliver(ctx, player, %{mission: mission} = run) do
    delivered = delivered(ctx, player, mission)

    done =
      if delivered + 1 >= mission.count,
        do: [{:advance_objective, player, mission.help, 1}],
        else: []

    {ended(ctx, player, run) ++
       bed(player, mission, delivered, mission.injured[run.creature_id]) ++
       [{:advance_objective, player, mission.lead, 1} | done] ++
       [{:timer, {:back, player, run.unit}, @back_ms}], Map.delete(runs(ctx), player)}
  end

  # The led one goes, and the crash site's own is there again at once.
  defp let_go(ctx, player) do
    case runs(ctx)[player] do
      nil ->
        {[], runs(ctx)}

      run ->
        {ended(ctx, player, run) ++ [{:show_to, player, run.unit}], Map.delete(runs(ctx), player)}
    end
  end

  defp ended(ctx, player, run) do
    despawn(ctx, {:led, player}) ++
      hunter_gone(ctx, player) ++
      [
        {:remove_aura, player, run.mission.aura},
        {:cancel_timer, {:follow, player}},
        {:cancel_timer, {:hunted, player}}
      ]
  end

  defp follow(led, at, to) do
    distance = Context.distance(at, to)

    if distance >= @follow_distance + @slack,
      do: [way(led, at, to, toward(to, at, @follow_distance / distance))],
      else: []
  end

  # A player on the terrain (or a jump above it) is followed over it: a straight line to one far ahead would cut through
  # the hills. Every look makes the way anew, so it need not reach further than some looks' run.
  defp way(led, at, {px, py, pz}, goal) do
    steps = max(ceil(Context.distance(at, goal) / @way_step), 1)
    points = for n <- 1..min(steps, @way_points), do: toward(at, goal, n / steps)

    case heights([{px, py, pz} | points]) do
      [ground | under] when is_number(ground) and abs(py - ground) <= @jump ->
        path =
          Enum.zip_with(points, under, fn {x, y, z}, height -> {x, height || y, z} end)

        {:move_path, led, path, @speed}

      _ ->
        {:move_to, led, goal, @speed}
    end
  end

  defp on_terrain({x, y, z} = at), do: {x, hd(heights([at])) || y, z}

  # The terrain under each point; nil where there is none (or no terrain file).
  defp heights(points) do
    case Terrain.map_name(@world) do
      nil -> Enum.map(points, fn _ -> nil end)
      map -> Terrain.heights(map, for({x, _, z} <- points, do: {x, z}))
    end
  end

  defp delivered?(at, mission) do
    Context.distance(at, mission.station) <= @station_reach or
      Context.distance(at, mission.ring) <= @beds_reach
  end

  # One the player killed lies where it fell.
  defp hunter_gone(ctx, player) do
    if Context.spawned(ctx, {:hunter, player}) == [],
      do: [],
      else: [{:despawn, {:alive, {:spawned, {:hunter, player}}}}]
  end

  # The point `share` of the way from one place to another.
  defp toward({x1, y1, z1}, {x2, y2, z2}, share),
    do: {x1 + (x2 - x1) * share, y1 + (y2 - y1) * share, z1 + (z2 - z1) * share}

  defp despawn(ctx, tag),
    do: if(Context.spawned(ctx, tag) == [], do: [], else: [{:despawn, {:spawned, tag}}])
end
