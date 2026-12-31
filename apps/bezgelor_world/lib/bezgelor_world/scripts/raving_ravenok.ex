defmodule BezgelorWorld.Scripts.RavingRavenok do
  @moduledoc """
  "Raving Ravenok" (Quest2 6597, Ellevar; GitHub #2260, #3847), as two recordings of the retail quest show it:

    * BezScemy, 2016, https://www.youtube.com/watch?v=dLfSKeKixrU&t=1140
    * Ghost Ravenstorm, 2018, https://www.youtube.com/watch?v=jI__2rhHVUw&t=10310

  Its objectives, by index: 0 "Catch Escaped Ravenok using Splorg Bait ... and return them to Dio" (12876, 5 of them), 1 "Lure
  Goldy out of hiding ... with the Veggie Bait, and beat it to submission" (12906). Both are this script's.

  **The catch.** The player throws the bait (Spell4 36683, the step's quest ability, `BezgelorWorld.Quest.ZoneAbilities`) at
  an Escaped Ravenok. A rope ties it to the player at once, the bait lies before it, it bites and the bait bursts under a blow
  in the player's name (the number of 2018 is that of Spell4 36700). 5 s after the throw it turns friendly and follows, and
  each that follows slows the player by a stack of Spell4 37625; the bait's own cast prerequisite (12422) allows five. It is
  the shore's own ravenok, which everybody sees on its rope: a bait aimed at one that is led already gets text 574501, and one
  thrown without a target takes the nearest that nobody leads.

  **The return.** As the player comes to Mistymurk Road (zone 4289) the slow ends, and each ravenok runs on its rope to a
  place of its own beside Dio. There it goes and counts, and a tame bird stands in its place from then on: units of
  `designed_scenery.json`, each with a gate on the quest's progress (`BezgelorWorld.Zone.VisibilityGates`).

  **Goldy.** The Veggie Bait is placed on the Bait Rock (60069, a 2 s cast): it drops there and earth flies up. It stands
  there a while and runs off as Goldy comes out of the trees and attacks who placed it. She does not die: at a quarter of her
  health she gives up, turns friendly and runs home to the camp.

  Designed, with what the recordings do not show (docs/design/designed-values.md, "Raving Ravenok's catch and return" and
  "Goldy gives up"): who logs out, leaves the world or abandons the quest lets their ravenok go, and so does who gets
  `lose_range/0` away from one that follows, as a player who dies and wakes far off does. Each is back at its own place on the
  shore after its respawn time. A Goldy that leaves a fight without giving up goes, as does one whose player leaves the world,
  and the rock takes a bait again.
  """
  use BezgelorWorld.Script, map: 22, objectives: [12_876, 12_906]

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Quest.{QuestLog, ZoneAbilities}
  alias BezgelorWorld.Script.Context

  @quest 6597
  @accepted 1
  @catch_index 0
  @catch_step 12_876
  @count 5
  @goldy_index 1
  @goldy_step 12_906

  # Faction2 of the Trained Ravenok: a friend.
  @friend 219

  # -- the catch
  @ravenok 33_483
  @throw 36_683
  @bait 32_499
  # The client's rope that hangs (Rope_01_TAN) between a chest and a head: another quest's, "Mammodin Tied Off". Its missile 4596,
  # the same rope from a hand to a chest, has no spell in the client.
  @rope 80_454
  @slowed 37_625
  @max_led 5
  @rope_ms 900
  @rope_held_ms 60_000
  @rope_again_ms 59_500
  @bait_ms 1_650
  @bite_ms 2_300
  @burst_ms 2_800
  @lead_ms 5_000
  # Ravenok - Auto-Attack #1, its bite.
  @bite 28_704
  # Generic Target Gib - Instant Kill; and the faction of Goldy.
  @gib 36_700
  @foe 1059
  # How far before the ravenok the bait lies (m).
  @bait_ahead 2.0

  # Designed: how it follows, as a vanity pet (`BezgelorWorld.Zone.VanityPets`), one behind the other.
  @follow_ms 500
  @follow_distance 3.0
  @spacing 1.5
  @slack 2.0
  @speed 9.0
  # One that has fallen behind catches up.
  @behind 12.0
  @catch_up_speed 14.0
  @lose_range 80.0

  # Text "Use your T key to throw Splorg Bait ...", once a stay, as the player first comes within the step's circle on the shore
  # (WorldLocation2 25805); and "already leashed by someone else".
  @how_to 299_369
  @leashed_already 574_501
  @panel_ms 5_000
  @shore {-2500.99, -797.05, -3079.15}
  @shore_radius 110.0
  @shore_zone 1749
  @look_ms 1_000

  # -- the return
  @road_zone 4289
  # WorldLocation2 25807, the place the objective's text links, and the 15 m a map marker counts from (`ObjectiveRules`).
  @return_place {-2477.014, -763.774, -2944.055}
  @return_reach 15.0
  # WorldLocation2 45642 to 45644, 25862 and 25861: the first to the fifth ravenok's place.
  @places {{-2475.38, -763.84, -2936.15}, {-2472.07, -763.83, -2936.16},
           {-2468.44, -763.71, -2936.16}, {-2487.98, -763.54, -2954.66},
           {-2487.05, -763.82, -2950.29}}
  # They count in the order of their places: the tame bird that shows is the next one's.
  @apart_ms 300

  # -- Goldy
  @rock 60_069
  @veggie 33_669
  @goldy 33_665
  # On the rock; and WorldLocation2 45684, in the trees, and 45685, where the bait was seen running to.
  @rock_top {-2335.957, -744.75, -2975.254}
  # It falls on it from this high (m), in this time, and a burst of earth goes up (VisualEffect 15253, of Spell4 34748 "Shoot
  # Veggie", another quest's of the zone).
  @falls_from 2.2
  @falls_ms 300
  @earth 15_253
  @see_range 155.0
  @hiding {-2329.89, -736.11, -2931.26}
  @hiding_yaw 0.276
  @veggie_flees {-2299.63, -736.81, -2957.13}
  @veggie_ms 500
  @goldy_ms 1_600
  @flee_ms 3_200
  @veggie_gone_ms 8_000
  @flee_speed 8.0
  @goldy_speed 10.5
  # She fought on at 52 %, and had given up at 15 % and at 11 %.
  @gives_up_pct 25
  @home_ms 1_100
  # WorldLocation2 25860, Goldy's place in the camp, along the road.
  @way_home [
    {-2370.0, -757.0, -2972.0},
    {-2420.0, -762.0, -2962.0},
    {-2486.19, -763.95, -2946.21}
  ]
  # Then a fifth of her health comes back each second.
  @recovers_ms 1_150
  @recovers_pct 20
  @idle_ms 60_000

  @doc "How near the return place (metres) the led ravenok go to their places, wherever the road's zone begins."
  def return_reach, do: @return_reach

  @doc "How long after the throw a caught ravenok follows (ms)."
  def lead_ms, do: @lead_ms

  @doc "How far (metres) from its player a ravenok that follows is let go."
  def lose_range, do: @lose_range

  @doc "The share of her health (percent) below which Goldy gives up."
  def gives_up_pct, do: @gives_up_pct

  @doc "How often (ms) a Goldy that has not given up is checked: one out of combat then goes."
  def idle_ms, do: @idle_ms

  # The state: `led`, by player the ravenok on their ropes in the order caught (`phase` :eating, :following or :returning);
  # `told`, who has been told how to throw; `goldy`, by player their Goldy's scene (:coming, :fighting or :home).
  @start %{led: %{}, told: MapSet.new(), goldy: %{}}

  @impl true
  def on_load(_ctx), do: {[], @start}

  # -- the catch -----------------------------------------------------------------------------------

  # The bait landed.
  @impl true
  def on_signal(:baited, %{player: player, targets: targets}, ctx) do
    s = state(ctx)
    led = led(s, player)

    with true <- catching?(ctx, player) and length(led) < @max_led,
         %{guid: unit} = ravenok <- ravenok(ctx, targets) do
      cond do
        not leashed?(s, unit) -> catch_it(s, player, ravenok)
        # They aimed at one that is led. Without a target the throw went to the nearest, often their own beside them.
        Context.target(ctx, player) == unit -> [panel(player, @leashed_already)]
        free = nearest_free(ctx, s, player) -> catch_it(s, player, free)
        true -> :ok
      end
    else
      _ -> :ok
    end
  end

  # Who comes to the rock while their Goldy is about is not offered it.
  def on_signal(:near_rock, %{player: player, rock: rock}, ctx),
    do: if(is_map_key(state(ctx).goldy, player), do: [in_use(player, rock, true)], else: :ok)

  # A fight of a Goldy ended with nobody left in it (not the one she gives up in: `on_unit_yield` has been told by then).
  def on_signal(:goldy_resets, %{goldy: guid}, ctx) do
    case goldys_player(ctx, guid) do
      nil -> :ok
      player -> [{:timer, {:goldy_lost, player}, 100}]
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp catch_it(s, player, %{guid: unit, faction: faction} = ravenok),
    do:
      {caught(player, ravenok),
       put_led(s, player, led(s, player) ++ [%{unit: unit, faction: faction, phase: :eating}])}

  defp caught(player, %{guid: unit}) do
    # (one the player fought stops fighting)
    [
      {:evade, unit},
      {:set_flags, unit, %{passive: true, stationary: true, invulnerable: true}}
      | for(
          {step, ms} <- [
            rope: @rope_ms,
            bait: @bait_ms,
            bite: @bite_ms,
            burst: @burst_ms,
            lead: @lead_ms
          ],
          do: {:timer, {step, unit}, ms, player}
        )
    ]
  end

  defp ahead(%{position: {x, y, z}, rotation: {yaw, _, _}}, metres),
    do: {x - metres * :math.sin(yaw), y, z - metres * :math.cos(yaw)}

  @impl true
  # (the client draws the rope for as long as its cast goes on, and the server holds one open for a minute at most)
  def on_timer({:rope, unit}, player, ctx) do
    with %{phase: phase} <- Enum.find(led(state(ctx), player), &(&1.unit == unit)),
         %{} = ravenok <- Context.creature(ctx, unit) do
      # (one that eats goes on looking at its bait; one that is led looks at the player, as the cast has it)
      facing = if phase == :eating, do: ahead(ravenok, @bait_ahead), else: false

      cast = [
        visual_only: true,
        visual_target: true,
        hold_facing: facing,
        hold_finish_ms: @rope_held_ms
      ]

      [{:cast, unit, @rope, player, cast}, {:timer, {:rope, unit}, @rope_again_ms, player}]
    else
      _ -> :ok
    end
  end

  def on_timer({:bait, unit}, _player, ctx) do
    case Context.creature(ctx, unit) do
      %{} = ravenok ->
        at = ahead(ravenok, @bait_ahead)

        [
          {:spawn, @bait, at, tag: {:bait, unit}, level: 9},
          {:set_flags, {:spawned, {:bait, unit}},
           %{
             passive: true,
             never_fights: true,
             stationary: true,
             no_loot: true,
             no_experience: true
           }}
        ]

      _ ->
        :ok
    end
  end

  def on_timer({:bite, unit}, _player, _ctx),
    do: [{:cast, unit, @bite, {:spawned, {:bait, unit}}, visual_only: true}]

  # The player's own blow: the recording of 2018 shows its number, 1236862, as the bait bursts. The spell is for a foe.
  def on_timer({:burst, unit}, player, _ctx) do
    bait = {:spawned, {:bait, unit}}
    [{:set_faction, bait, @foe}, {:player_cast, player, @gib, bait}]
  end

  def on_timer({:lead, unit}, player, ctx) do
    s = state(ctx)

    led =
      for bird <- led(s, player),
          do: if(bird.unit == unit, do: %{bird | phase: :following}, else: bird)

    # (what is left of the bait goes, also when its player could not strike it: dead, or too far off by then)
    {[
       {:despawn, {:spawned, {:bait, unit}}},
       {:set_faction, unit, @friend},
       {:apply_aura, player, @slowed},
       {:timer, {:follow, player}, @follow_ms}
     ], put_led(s, player, led)}
  end

  def on_timer({:follow, player}, _data, ctx) do
    s = state(ctx)

    with %{position: position} <- Context.player(ctx, player),
         [_ | _] = following <- for(%{phase: :following} = bird <- led(s, player), do: bird) do
      {lost, near} = Enum.split_with(following, &lost?(ctx, &1, position))

      cond do
        lost != [] ->
          {actions, s} = let_go(ctx, s, player, lost)
          {actions ++ [{:timer, {:follow, player}, @follow_ms}], s}

        Context.distance(position, @return_place) <= @return_reach ->
          return(ctx, player)

        true ->
          follow(ctx, position, near) ++ [{:timer, {:follow, player}, @follow_ms}]
      end
    else
      _ -> :ok
    end
  end

  # -- the return ----------------------------------------------------------------------------------

  def on_timer({:home, unit}, player, ctx) do
    s = state(ctx)

    case Enum.split_with(led(s, player), &(&1.unit == unit)) do
      {[bird], left} ->
        {goes(bird) ++ [{:advance_objective, player, @catch_step, 1}], put_led(s, player, left)}

      _ ->
        :ok
    end
  end

  # -- on the shore --------------------------------------------------------------------------------

  def on_timer({:look, player}, _data, ctx),
    do: if(Context.world_zone(ctx, player) == @shore_zone, do: tell(ctx, player), else: :ok)

  # -- Goldy ---------------------------------------------------------------------------------------

  def on_timer({:veggie, player}, _data, _ctx) do
    {x, y, z} = @rock_top
    veggie = {:spawned, {:veggie, player}}
    above = {x, y + @falls_from, z}

    [
      {:spawn, @veggie, above, tag: {:veggie, player}, level: 9, keep_height: true},
      {:set_flags, veggie, %{passive: true, invulnerable: true, untargetable: true}},
      {:pose, veggie, [{0, above, @hiding}, {@falls_ms, @rock_top, @hiding}], :off_ground},
      {:timer, {:lands, player}, @falls_ms}
    ]
  end

  def on_timer({:lands, player}, _data, _ctx),
    do: [{:visual_effect, {:spawned, {:veggie, player}}, @earth, @see_range}]

  def on_timer({:goldy, player}, _data, ctx) do
    s = state(ctx)

    {[
       {:spawn, @goldy, @hiding,
        tag: {:goldy, player},
        level: 9,
        yaw: @hiding_yaw,
        experience: false,
        yields_at: @gives_up_pct},
       {:set_run_speed, {:spawned, {:goldy, player}}, @goldy_speed},
       {:set_leash, {:spawned, {:goldy, player}}, 80.0},
       {:engage, {:spawned, {:goldy, player}}, player},
       {:timer, {:goldy_idle, player}, @idle_ms}
     ], %{s | goldy: Map.put(s.goldy, player, :fighting)}}
  end

  def on_timer({:flee, player}, _data, _ctx),
    do: [{:move_to, {:spawned, {:veggie, player}}, @veggie_flees, @flee_speed}]

  def on_timer({:veggie_gone, player}, _data, _ctx),
    do: [{:despawn, {:spawned, {:veggie, player}}}]

  def on_timer({:goldy_home, player}, _data, ctx) do
    case goldy(ctx, player) do
      %{position: at} ->
        [
          {:patrol, {:spawned, {:goldy, player}}, @way_home,
           speed: @goldy_speed, mode: :cyclic, ground: true},
          {:timer, {:goldy_gone, player}, way_ms([at | @way_home], @goldy_speed)}
        ]

      nil ->
        goldy_gone(ctx, player)
    end
  end

  def on_timer({:goldy_health, player}, _data, ctx) do
    with %{health: health, max_health: max} when health < max <- goldy(ctx, player) do
      [
        {:set_health, {:spawned, {:goldy, player}},
         min(health + div(max * @recovers_pct, 100), max)},
        {:timer, {:goldy_health, player}, 1_000}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:goldy_idle, player}, _data, ctx) do
    if match?(%{in_combat?: true}, goldy(ctx, player)),
      do: [{:timer, {:goldy_idle, player}, @idle_ms}],
      else: lost_goldy(ctx, player)
  end

  def on_timer({:goldy_lost, player}, _data, ctx) do
    if match?(%{in_combat?: true}, goldy(ctx, player)), do: :ok, else: lost_goldy(ctx, player)
  end

  def on_timer({:goldy_gone, player}, _data, ctx), do: goldy_gone(ctx, player)
  def on_timer(_name, _data, _ctx), do: :ok

  # The bait is placed.
  @impl true
  def on_activate(%{guid: player}, %{creature_id: @rock, guid: rock}, _kind, ctx) do
    s = state(ctx)

    if is_map_key(s.goldy, player) or not subduing?(ctx, player) do
      :ok
    else
      {[
         in_use(player, rock, true),
         {:timer, {:veggie, player}, @veggie_ms},
         {:timer, {:goldy, player}, @goldy_ms},
         {:timer, {:flee, player}, @flee_ms},
         {:timer, {:veggie_gone, player}, @veggie_gone_ms}
       ], %{s | goldy: Map.put(s.goldy, player, :coming)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The hit that made her give up. It counts for everybody who fought her and is at the step.
  @impl true
  def on_unit_yield(%{guid: guid, creature_id: @goldy, credited: players}, _attacker, ctx) do
    case goldys_player(ctx, guid) do
      nil ->
        :ok

      player ->
        s = state(ctx)

        {[{:cancel_timer, {:goldy_idle, player}}, {:set_faction, guid, @friend}] ++
           for(p <- players, subduing?(ctx, p), do: {:advance_objective, p, @goldy_step, 1}) ++
           [
             {:timer, {:goldy_health, player}, @recovers_ms},
             {:timer, {:goldy_home, player}, @home_ms}
           ], %{s | goldy: Map.put(s.goldy, player, :home)}}
    end
  end

  def on_unit_yield(_unit, _attacker, _ctx), do: :ok

  # -- who comes and goes --------------------------------------------------------------------------

  @impl true
  def on_enter_zone(%{guid: player}, @road_zone, ctx) do
    if Enum.any?(led(state(ctx), player), &(&1.phase == :following)),
      do: return(ctx, player),
      else: :ok
  end

  def on_enter_zone(%{guid: player}, @shore_zone, ctx), do: tell(ctx, player)
  def on_enter_zone(_player, _zone, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) do
    if new == @accepted do
      :ok
    else
      {actions, s} = let_go(ctx, state(ctx), player, led(state(ctx), player))

      # (one who gave her up is done with her; one who subdued her sees her run home)
      if Map.get(s.goldy, player) in [:coming, :fighting],
        do: with_goldy_gone(ctx, player, actions, s),
        else: {actions, s}
    end
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Nobody comes into the world with a ravenok on a rope, so nothing slows them.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    if led(state(ctx), player) == [] and Context.has_aura?(ctx, player, @slowed),
      do: [{:remove_aura, player, @slowed}],
      else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    s = state(ctx)
    {actions, s} = let_go(ctx, s, player, led(s, player))
    s = %{s | told: MapSet.delete(s.told, player)}

    if is_map_key(s.goldy, player),
      do: with_goldy_gone(ctx, player, actions, s),
      else: {actions, s}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp led(s, player), do: Map.get(s.led, player, [])
  defp put_led(s, player, []), do: %{s | led: Map.delete(s.led, player)}
  defp put_led(s, player, led), do: %{s | led: Map.put(s.led, player, led)}

  defp leashed?(s, unit),
    do: Enum.any?(s.led, fn {_player, led} -> Enum.any?(led, &(&1.unit == unit)) end)

  # Is the catch open: the quest accepted and fewer than five returned?
  defp catching?(ctx, player), do: at_step?(ctx, player, @catch_index)
  defp subduing?(ctx, player), do: at_step?(ctx, player, @goldy_index)

  defp at_step?(ctx, player, index) do
    case Context.quest_log(ctx, player) do
      %QuestLog{} = log -> QuestLog.objective_active?(log, @quest, index)
      _ -> false
    end
  end

  # The first living ravenok among the cast's units.
  defp ravenok(ctx, targets) do
    Enum.find_value(targets, fn unit ->
      with %{creature_id: @ravenok, alive?: true} = creature <- Context.creature(ctx, unit),
           do: creature,
           else: (_ -> nil)
    end)
  end

  defp lost?(ctx, %{unit: unit}, position) do
    case Context.creature(ctx, unit) do
      %{position: at} -> Context.distance(at, position) > @lose_range
      nil -> true
    end
  end

  # Each runs up behind the player, the first caught nearest.
  defp follow(ctx, {px, py, pz} = position, following) do
    for {%{unit: unit}, place} <- Enum.with_index(following),
        %{position: {x, y, z} = at} <- [Context.creature(ctx, unit)],
        keep = @follow_distance + place * @spacing,
        distance = Context.distance(at, position),
        distance >= keep + @slack do
      k = keep / distance
      speed = if distance > @behind, do: @catch_up_speed, else: @speed
      {:move_to, unit, {px + (x - px) * k, py + (y - py) * k, pz + (z - pz) * k}, speed}
    end
  end

  # Those that follow run to their places, the first caught to the first free one.
  defp return(ctx, player) do
    s = state(ctx)
    returned = Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @catch_index, @count)
    on_the_way = Enum.count(led(s, player), &(&1.phase == :returning))
    following = for %{phase: :following} = bird <- led(s, player), do: bird

    {actions, _last} =
      following
      |> Enum.with_index(returned + on_the_way)
      |> Enum.flat_map_reduce(0, fn {%{unit: unit}, index}, last ->
        place = elem(@places, min(index, @count - 1))

        ms =
          case Context.creature(ctx, unit) do
            %{position: at} -> way_ms([at, place], @speed)
            nil -> 0
          end

        ms = max(ms, last + @apart_ms)
        {[{:move_to, unit, place, @speed}, {:timer, {:home, unit}, ms, player}], ms}
      end)

    led =
      for bird <- led(s, player),
          do: if(bird.phase == :following, do: %{bird | phase: :returning}, else: bird)

    {[{:remove_aura, player, @slowed}, {:cancel_timer, {:follow, player}} | actions],
     put_led(s, player, led)}
  end

  # These ravenok go, each to be back at its own place on the shore after its respawn time. With the last one the slow ends.
  defp let_go(_ctx, s, _player, []), do: {[], s}

  defp let_go(_ctx, s, player, birds) do
    units = for %{unit: unit} <- birds, do: unit
    left = Enum.reject(led(s, player), &(&1.unit in units))
    slowing = Enum.count(birds, &(&1.phase == :following))
    still = Enum.count(left, &(&1.phase == :following))

    slow =
      cond do
        slowing == 0 ->
          []

        true ->
          [
            {:remove_aura, player, @slowed}
            | List.duplicate({:apply_aura, player, @slowed}, still)
          ]
      end

    actions =
      for %{unit: unit} = bird <- birds,
          action <-
            [{:despawn, {:spawned, {:bait, unit}}} | goes(bird)] ++
              for(
                step <- [:rope, :bait, :bite, :burst, :lead, :home],
                do: {:cancel_timer, {step, unit}}
              ),
          do: action

    {actions ++ slow, put_led(s, player, left)}
  end

  # It goes, and will come back after its respawn time as the wild ravenok it was (a respawn keeps flags and faction).
  defp goes(%{unit: unit, faction: faction}) do
    [
      {:leave, unit},
      {:clear_flags, unit, [:passive, :stationary, :invulnerable]},
      {:set_faction, unit, faction}
    ]
  end

  # The nearest living ravenok within the bait's reach of the player that nobody leads.
  defp nearest_free(ctx, s, player) do
    with %{position: at} <- Context.player(ctx, player) do
      ctx
      |> Context.creatures_in_range(at, ZoneAbilities.radius(@throw))
      |> Enum.filter(&(&1.creature_id == @ravenok and &1.alive? and not leashed?(s, &1.guid)))
      |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
    end
  end

  # How to throw, once, as the player first comes within the step's circle.
  defp tell(ctx, player) do
    s = state(ctx)

    with false <- MapSet.member?(s.told, player),
         true <- catching?(ctx, player),
         %{position: at} <- Context.player(ctx, player) do
      if Context.distance(at, @shore) <= @shore_radius,
        do: {[panel(player, @how_to)], %{s | told: MapSet.put(s.told, player)}},
        else: [{:timer, {:look, player}, @look_ms}]
    else
      _ -> :ok
    end
  end

  defp panel(player, text_id),
    do:
      {:packet, player, ServerStoryPanelCustomShow.new(:default, text_id, duration_ms: @panel_ms)}

  defp goldy(ctx, player) do
    Enum.find_value(Context.spawned(ctx, {:goldy, player}), &Context.creature(ctx, &1))
  end

  defp goldys_player(ctx, guid) do
    Enum.find_value(state(ctx).goldy, fn {player, _phase} ->
      if guid in Context.spawned(ctx, {:goldy, player}), do: player
    end)
  end

  # Nobody subdued her.
  defp lost_goldy(ctx, player),
    do: if(Map.get(state(ctx).goldy, player) == :home, do: :ok, else: goldy_gone(ctx, player))

  defp goldy_gone(ctx, player), do: with_goldy_gone(ctx, player, [], state(ctx))

  # She and the bait go, and the rock takes a bait again.
  defp with_goldy_gone(ctx, player, actions, s) do
    steps = [
      :veggie,
      :lands,
      :goldy,
      :flee,
      :veggie_gone,
      :goldy_health,
      :goldy_home,
      :goldy_idle,
      :goldy_lost,
      :goldy_gone
    ]

    {x, _, z} = @rock_top

    rocks =
      for rock <- Context.placed_at(ctx, @rock, {x, z}, 5.0), do: in_use(player, rock, false)

    {actions ++
       for(step <- steps, do: {:cancel_timer, {step, player}}) ++
       [{:despawn, {:spawned, {:goldy, player}}}, {:despawn, {:spawned, {:veggie, player}}}] ++
       rocks, %{s | goldy: Map.delete(s.goldy, player)}}
  end

  # The client takes the mark, the highlight and the prompt off a unit in use.
  defp in_use(player, rock, in_use?),
    do: {:packet, player, %ServerUnitInUse{unit_id: rock, in_use: in_use?}}

  defp way_ms(points, speed) do
    metres =
      points
      |> Enum.zip(tl(points))
      |> Enum.map(fn {a, b} -> Context.distance(a, b) end)
      |> Enum.sum()

    round(metres / speed * 1000)
  end

  defmodule Bait do
    @moduledoc "Throw Splorg Bait, 36683, told to the quest's map script (`BezgelorWorld.Scripts.RavingRavenok`)."
    use BezgelorWorld.Script, spell: 36_683

    @impl true
    def on_cast(player, _spell4_id, targets, _ctx),
      do: [{:signal, :map, :baited, %{player: player, targets: targets}}]
  end

  defmodule Goldy do
    @moduledoc "Tells `BezgelorWorld.Scripts.RavingRavenok` that a fight with Goldy is over with nobody left in it."
    use BezgelorWorld.Script, creature: 33_665

    @impl true
    def on_evade(ctx), do: [{:signal, :map, :goldy_resets, %{goldy: owner(ctx).guid}}]
  end

  defmodule Rock do
    @moduledoc "Tells `BezgelorWorld.Scripts.RavingRavenok` who comes to the Bait Rock."
    use BezgelorWorld.Script, creature: 60_069, range: 60.0

    @impl true
    def on_enter_range(%{guid: player}, ctx),
      do: [{:signal, :map, :near_rock, %{player: player, rock: owner(ctx).guid}}]
  end
end
