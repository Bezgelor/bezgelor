defmodule BezgelorWorld.Scripts.TheStrain do
  @moduledoc """
  Straining to be Heard in Exo-Lab X39 (world 2189, `drusera-micro-instance-2`) for Exiles (8872) and Dominion (8873):
  Drusera leads the player through the lab, whose records tell what the Strain are.

  The client's event "The Strain" (448) is the run's list of steps (`public_event_definitions.json`). One run goes on at a
  time: a group shares it, and a player with the open quest who comes in while none goes on starts it. The quest's last
  step, "Explore Exo-Lab X39" (QuestObjective 15942, 15945), names no unit, and its direction leads to a place of 250 m
  radius that holds the whole lab. This script owns both objectives, so no general rule does them on arrival: the way
  out at the end does.

  Who says what, where and when is a recording's (FD5bjh9uK10, 2016, read at one frame a second; the order also in
  jJbSpFEjFUM, 2014, and EctVO8aLzDk, 2018): `@scenes`, in ms from the start of the scene.
  Where somebody walks to or appears in them is one of the client's own markers of the world (WorldLocation2); the
  ambush comes round Drusera.
  """
  use BezgelorWorld.Script, map: 2189, kind: :instanced_map, objectives: [15_942, 15_945]

  alias BezgelorData.Instances
  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.ExoLabX39Ravager
  alias BezgelorWorld.Lore.Datacubes
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.OpeningDoors.Lines

  @event 448
  @quests [8872, 8873]

  # The steps (PublicEventObjective).
  @speak 1898
  @listen 2485
  @attempt 2111
  @find_device 1899
  @enter 2105
  @clear 1961
  @first_room 1901
  @eggs 1902
  @first_cube 1904
  @access 1958
  @to_second 1903
  @ambush 2081
  @second_room 2114
  @about_cube 2080
  @waves 1905
  @second_cube 1906
  @programming 1959
  @to_chamber 1907
  @find_controls 2102
  @deactivate 1908
  @third_cube 1909
  @leave 1910
  @ravager 1911
  @flee 1912

  @drusera 49_290
  @drusera_name 445_247
  @avatar 50_086
  # "Swap Red to Green Caretaker": the avatar takes the look and the name of Creature2 50088.
  @turn_green 70_290
  # Her blast at the Caretaker.
  @blast 48_238

  # What the flame has to reach at the laser wall and at the growth ("Spell Target Trigger").
  @flame_target 49_466
  # The laser wall: shooters on the left, catchers on the right (WorldLocation2, in pairs), and the beam between them.
  # The client names no spell for it: a security beam of the same kind, a channel from one unit to another (guess).
  @shooter 56_361
  @catcher 56_362
  @gate 56_419
  @lasers Enum.zip(43_578..43_583, 43_584..43_589)
  # The recording (1:00 to 1:50) has sixteen thin beams, from each of the four lower shooters to each of the four lower
  # catchers; the two pairs above them stay dark there. Which spell draws them no table says. This green one is the
  # nearest found in the client, but thicker, and sixteen of it hide the door: each shooter reaches two catchers here.
  # It is drawn for 2 s, so it is cast again as it fades.
  @beam 45_963
  @beam_ms 2_000
  @beams [{0, 0}, {1, 1}, {2, 2}, {3, 3}, {0, 1}, {1, 0}, {2, 3}, {3, 2}]
  # (the field's own size is the door's; the recording's spans the passage)
  @gate_scale 3.0
  @barricade 49_446
  # (its model hangs from its middle: this fills the iris)
  @barricade_rise 5.0
  @barricade_scale 1.4
  # The iris doors ("Door - Open" and "Door - Closed") and the stunned specimens in the entrance hall's pods.
  @open_door 50_754
  @locked_door 50_081
  @in_pods [50_322, 50_327, 50_328, 50_329]
  # The growth that only burns ("Decorative ..."): it fights nobody and leaves nothing.
  @growth_units [49_232, 49_241, 49_242, 49_245, 49_246, 49_247, 49_249]
  # What the hall's two pods show in turn, and for how long: an egg, a creeper, what is left of it (the recording's 2:46
  # to 3:22).
  @pods [{-57.0, -7.6, 13.1}, {48.1, -7.6, 13.1}]
  @pod_turns [{50_206, 4_000}, {50_204, 14_000}, {50_205, 6_000}]
  # The creepers in the entrance hall while the player flees, two and two (17:42 to 17:52): read off the film.
  @on_the_way_out [
    {-24.0, -0.4, 128.0},
    {-26.0, -0.4, 130.0},
    {-34.0, -0.2, 138.0},
    {-36.0, -0.2, 136.0}
  ]
  @egg 49_239
  @field 49_652
  # What Drusera holds the Ravager down with.
  @hold 47_599
  @giant 49_391
  # Each datacube twice: the one with the lore, for a player who has not read it, and the one that only counts.
  @cubes %{
    @first_cube => {49_599, 49_525, 677},
    @second_cube => {59_356, 49_650, 678},
    @third_cube => {59_357, 49_651, 679}
  }

  # Where they stand (WorldLocation2).
  @at_wall 39_297
  @at_console 39_976
  @avatar_at_wall 39_802
  @avatar_at_device 39_803
  @corridor 43_644
  @corridor_growth 43_647
  @hall 40_080
  @first_room_door 39_734
  @first_room_at 39_974
  @first_console 39_777
  @second_room_door 39_735
  @second_room_at 39_770
  @second_console 39_776
  @field_controls 39_793
  # The third datacube stands at the Ravager's feet.
  @cube_at 45_759
  @way_out 39_707
  @pod 38_927
  @pace 10.0
  @heal 47_532
  @heal_ms 6_000
  @heal_words [505_743, 505_744, 505_745]

  @check_ms 250
  # How long after the laser wall falls she speaks of the growth, if it still stands. Our choice, near the
  # recordings' 15 to 20 s.
  @stuck_ms 18_000

  @creeper 49_082
  @scenes %{
    greet: [{1, {:say, :drusera, 449_067}}],
    listen: [
      {1, {:say, :drusera, 449_071}},
      {8_000, {:say, :drusera, 449_084}},
      {14_000, {:say, :drusera, 449_090}},
      {19_000, {:say, :drusera, 454_465}},
      {19_500, {:done, @listen}},
      {20_000, {:go, :drusera, @at_console}}
    ],
    denied: [
      {500, {:say, :drusera, 454_467}},
      {3_000, {:go, :drusera, @at_wall}},
      {8_000, {:come, :avatar, @avatar_at_wall}},
      {9_500, {:say, :avatar, 452_162}},
      {14_500, {:say, :drusera, 452_175}},
      {17_000, {:cast, :drusera, @blast, :avatar}},
      {19_000, {:aura, :avatar, @turn_green}},
      {21_500, {:say, :avatar, 452_164}},
      {25_500, {:say, :avatar, 452_166}},
      {27_000, {:go, :avatar, @avatar_at_device}},
      {29_500, {:done, @attempt}}
    ],
    at_device: [{1, {:say, :avatar, 452_167}}],
    armed: [
      {1_500, {:say, :avatar, 454_385}},
      {4_000, {:go, :avatar, @avatar_at_wall}}
    ],
    protest: [
      {1, {:say, :avatar, 452_168}},
      {4_000, {:cast, :drusera, @blast, :avatar}},
      {7_000, {:say, :avatar, 452_174}},
      {8_500, {:gone, :avatar}}
    ],
    ready: [
      {1_000, {:say, :drusera, 454_384}},
      {2_500, {:go, :drusera, @corridor}},
      {5_500, {:go, :drusera, @corridor_growth}}
    ],
    hall: [
      {1, {:go, :drusera, @hall}},
      {5_000, {:say, :drusera, 535_008}},
      {14_000, {:say, :drusera, 449_091}},
      {21_000, {:say, :drusera, 534_991}},
      {22_000, {:go, :drusera, 40_083}}
    ],
    specimens: [
      {1, {:go, :drusera, @first_room_at}},
      {500, {:say, :drusera, 453_258}},
      {6_000, {:say, :drusera, 449_103}},
      {10_000, {:say, :drusera, 449_102}}
    ],
    first_cube: [
      {1_000, {:say, :drusera, 449_143}},
      {8_000, {:say, :drusera, 453_261}},
      {9_500, {:go, :drusera, @first_console}}
    ],
    at_first_console: [{1, {:say, :drusera, 531_623}}],
    unlocked: [
      {1, {:say, :drusera, 453_264}},
      {3_000, {:go, :drusera, @hall}}
    ],
    # Creepers first; the Maulers drop in as she speaks (8:33 and 8:38).
    ambush: [
      {1, {:pack, [@creeper, @creeper, @creeper]}},
      {4_000, {:say, :drusera, 453_265}},
      {4_500, {:pack, [49_093, 49_093]}},
      {8_000, {:go, :drusera, 40_084}}
    ],
    beasts: [
      {1, {:go, :drusera, 39_975}},
      {500, {:say, :drusera, 449_131}},
      {12_000, {:go, :drusera, @second_room_at}}
    ],
    # (a player who runs ahead opens this before she has left the door: her walk is the first beat here too)
    no_cube: [{1, {:go, :drusera, @second_room_at}}, {4_000, {:say, :drusera, 449_132}}],
    waves: [
      {1_000, {:say, :drusera, 449_133}},
      {9_000, :wave}
    ],
    second_cube: [
      {1_500, {:say, :drusera, 449_139}},
      {7_500, {:say, :drusera, 453_326}},
      {13_500, {:say, :drusera, 532_083}},
      {14_500, {:go, :drusera, @second_console}}
    ],
    at_second_console: [{1, {:say, :drusera, 455_202}}],
    chamber: [{500, {:say, :drusera, 449_161}}, {2_000, {:go, :drusera, @field_controls}}],
    controls: [
      {1, {:say, :drusera, 449_182}},
      {6_000, {:say, :drusera, 453_328}}
    ],
    field_down: [
      {200, {:aura, {:creature_id, @giant}, @hold}},
      {250, {:held_down, @giant}},
      {1_000, {:say, :drusera, 453_329}}
    ],
    # The lines come when the cube's voice is over; a player who leaves the hall first does not hear them.
    third_cube: [
      {500, {:go, :drusera, @way_out}},
      {30_000, {:say, :drusera, 449_305}},
      {36_000, {:say, :drusera, 535_903}}
    ],
    found: [
      {1_500, {:say, :in_the_scene, 449_309}},
      {4_500, {:say, :in_the_scene, 449_310}},
      {ExoLabX39Ravager.duration_ms(), {:done, @leave}}
    ],
    alone: [{12_000, {:call, 546_025}}],
    run: [{1, {:call, 546_026}}]
  }
  # On coming into the entrance hall again: one of the bank (two recordings, two lines).
  @last_calls [546_028, 546_029, 546_030, 546_031]

  # The scene a step opens with.
  @openings %{
    @first_room => :hall,
    @first_cube => :first_cube,
    @ambush => :ambush,
    @to_second => :unlocked,
    @second_room => :beasts,
    @about_cube => :no_cube,
    @waves => :waves,
    @second_cube => :second_cube,
    @find_controls => :chamber,
    @deactivate => :controls,
    @third_cube => :field_down,
    @leave => :third_cube,
    @flee => :run
  }

  # A step that is done by coming to a place: the place, and how near. Our choice of the reach.
  @arrivals %{
    @first_room => {@first_room_door, 8.0},
    @to_second => {40_084, 25.0},
    @ambush => {@second_room_door, 8.0},
    @second_room => {@second_room_at, 14.0},
    @to_chamber => {40_084, 12.0},
    @find_controls => {@field_controls, 8.0}
  }

  # What a player who comes near is told, once in a run.
  @welcomes %{
    @speak => {:greet, @at_wall, 18.0},
    @find_device => {:at_device, @avatar_at_device, 15.0},
    @enter => {:protest, @at_wall, 20.0},
    @access => {:at_first_console, @first_console, 8.0},
    @programming => {:at_second_console, @second_console, 8.0}
  }

  # The five waves, read off the name plates of FD5bjh9uK10 (11:08 to 13:40): two Strangerot Maulers; two Biters and two
  # Gnawers; Boneclaw; three Biters; Slobbertooth, who has swallowed the datacube.
  @waves_of [
    [49_093, 49_093],
    [49_102, 49_102, 49_103, 49_103],
    [49_100],
    [49_102, 49_102, 49_102],
    [49_095]
  ]
  @calls [448_315, 448_316, 448_318]
  @wave_pause_ms 4_000
  @wave_leash 150.0

  def waves, do: @waves_of

  @doc "The scenes, for the test that every line and place is the client's."
  def scenes, do: @scenes

  @impl true
  def on_load(_ctx), do: {[], fresh()}

  defp fresh, do: %{step: nil, met: MapSet.new(), egg: nil, wave: 0, heal_at: nil}

  @impl true
  def on_add_to_map(%{type: :player, guid: guid} = player, ctx) do
    accepted = QuestLog.state(:accepted)

    if run(ctx).step == nil and
         Enum.any?(@quests, &(Context.quest_state(ctx, guid, &1) == accepted)),
       do: [{:public_event, :start, @event}],
       else: for({step, _units} <- @cubes, step != @third_cube, do: hide_cube(player, step))
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # The event says where the run stands: each step brings on its scene, once. (The event tells of an active step again
  # whenever its count changes. 1913, the sterilizer, stands beside the steps and is none of them.)
  @impl true
  def on_public_event_objective(@event, step, :active, _count, ctx) when step != 1913,
    do: if(run(ctx).step == step, do: :ok, else: opens(step, ctx))

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # A run may follow another in the same instance: what that one left standing goes, what it used up comes back, and the
  # doors it opened shut. (The rooms' own creatures stay dead, as in every instance.)
  @left_over [:wall, :growth, :third_cube, :way_out, :ambush, :wave] ++
               for(
                 {lore, plain, _id} <- Map.values(@cubes),
                 unit <- [lore, plain],
                 do: {:cube, unit}
               )
  @comes_back [@giant, @field, @egg]

  defp ready(ctx) do
    shut = [{:door, {:creature_id, @locked_door}, :close}, {:door, entrance(ctx), :close}]
    dark() ++ for(tag <- @left_over, do: {:despawn, {:spawned, tag}}) ++ shut ++ back(ctx)
  end

  defp back(ctx) do
    for %{creature_id: id, position: at} = unit <- units_of_the_data(),
        id in @comes_back,
        not Enum.any?(Context.creatures(ctx, id), &(Context.distance(&1.position, at) < 2.0)) do
      {:spawn, id, at,
       tag: :back,
       yaw: unit.yaw,
       display_info: unit.display_info,
       entity_type: unit.entity_type,
       keep_height: true}
    end
  end

  defp units_of_the_data, do: Instances.spawns(Instances.for_world(2189), :normal)

  defp opens(@speak, ctx) do
    {x, y, z} = marker(@corridor)
    {gx, gy, gz} = marker(@corridor_growth)

    walls = [
      {:spawn, @gate, {x, y, z - 4.0}, tag: :wall, keep_height: true, scale: @gate_scale},
      {:spawn, @flame_target, {x, y, z - 2.0}, tag: :wall, keep_height: true},
      {:spawn, @barricade, {gx, gy + @barricade_rise, gz - 2.8},
       tag: :growth, keep_height: true, scale: @barricade_scale},
      {:spawn, @flame_target, {gx, gy, gz - 2.0}, tag: :growth, keep_height: true}
    ]

    lasers =
      for {{from, to}, n} <- Enum.with_index(@lasers),
          {unit, at, end_} <- [{@shooter, from, :from}, {@catcher, to, :to}],
          do: {:spawn, unit, marker(at), tag: {:laser, end_, n}, keep_height: true}

    {lore, plain, _id} = @cubes[@third_cube]

    # (the client shows each player the one of the two that is theirs: prerequisites 29372 and 29373)
    third =
      for unit <- [lore, plain],
          do: {:spawn, unit, marker(@cube_at), tag: :third_cube, keep_height: true}

    still =
      for tag <- [:wall, :growth],
          do:
            {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, stationary: true}}

    # The Ravager stands in the containment field and can be neither fought nor hurt until Drusera is gone. (It is a unit
    # of the instance's data: `on_add_to_map` tells only of players and of what a script spawns.)
    held =
      for id <- [@giant | @in_pods],
          do:
            {:set_flags, {:creature_id, id},
             %{passive: true, invulnerable: true, stationary: true}}

    decor =
      for id <- @growth_units,
          do:
            {:set_flags, {:creature_id, id},
             %{passive: true, stationary: true, no_loot: true, no_experience: true}}

    {ready(ctx) ++
       walls ++
       still ++
       held ++
       decor ++
       lasers ++
       third ++
       come(:drusera, @at_wall) ++
       [{:timer, :beams, 500}, {:timer, :pods, 600, 0}, {:timer, :check, @check_ms}],
     %{run(ctx) | step: @speak}}
  end

  defp opens(@clear, ctx),
    do: {[{:timer, :stuck, @stuck_ms} | play(:ready)], %{run(ctx) | step: @clear}}

  # The Ravager is held down (`field_down`) until Drusera is gone. (Shown anew he has none of the effects of it.)
  defp opens(@ravager, ctx) do
    giant = {:creature_id, @giant}

    free = [
      {:despawn, unit(:drusera)},
      {:remove_aura, giant, @hold, :any},
      {:show_to, :players, giant},
      {:clear_flags, giant, [:passive, :invulnerable, :stationary]}
    ]

    {play(:alone) ++ free, %{run(ctx) | step: @ravager}}
  end

  # The entrance hall was empty when they came in; it is not on the way out.
  defp opens(@flee, ctx) do
    creepers =
      for at <- @on_the_way_out, do: {:spawn, @creeper, at, tag: :way_out, keep_height: true}

    {play(@openings[@flee]) ++ creepers, %{run(ctx) | step: @flee}}
  end

  defp opens(@enter, ctx),
    do: {play(:armed), %{run(ctx) | step: @enter}}

  defp opens(@listen, ctx),
    do: {play(:listen), %{run(ctx) | step: @listen}}

  defp opens(@attempt, ctx),
    do: {play(:denied), %{run(ctx) | step: @attempt}}

  defp opens(@eggs, ctx) do
    # One of the eggs has grown round the datacube. Which one is our choice: drawn at random in each run.
    egg = ctx |> Context.creatures(@egg) |> Enum.map(& &1.guid) |> random()
    {play(:specimens), %{run(ctx) | step: @eggs, egg: egg}}
  end

  defp opens(step, ctx) when is_map_key(@openings, step),
    do: {play(@openings[step]), %{run(ctx) | step: step}}

  defp opens(step, ctx), do: {[], %{run(ctx) | step: step}}

  # The iris behind the laser wall, and the one from the corridor into the hall.
  defp entrance(ctx), do: iris(ctx, @corridor)
  defp hall_door(ctx), do: iris(ctx, @corridor_growth)

  # The open iris nearest to a marker, on the way from the entrance into the hall.
  defp iris(ctx, place) do
    {_, _, z} = marker(place)

    door =
      ctx
      |> Context.creatures(@open_door)
      |> Enum.min_by(fn %{position: {_, _, dz}} -> abs(dz - z) end, fn -> nil end)

    door && door.guid
  end

  # A cast of the sterilizer reached `targets` (`Flame`). The laser wall holds until the Caretaker is gone.
  @impl true
  def on_signal(:flame, targets, ctx) do
    run = run(ctx)

    cond do
      run.step == @enter and :protest in run.met and Context.spawned(ctx, :avatar) == [] and
          hit?(ctx, :wall, targets) ->
        [{:cancel_timer, :beams}, {:despawn, {:spawned, :wall}} | dark()] ++
          [{:door, entrance(ctx), :open}, done(@enter)]

      run.step == @clear and hit?(ctx, :growth, targets) ->
        [{:despawn, {:spawned, :growth}}, done(@clear)]

      true ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp dark,
    do:
      for(
        {_pair, n} <- Enum.with_index(@lasers),
        end_ <- [:from, :to],
        do: {:despawn, {:spawned, {:laser, end_, n}}}
      )

  defp hit?(ctx, tag, targets), do: Enum.any?(Context.spawned(ctx, tag), &(&1 in targets))

  @impl true
  def on_unit_death(%{guid: guid, position: at} = unit, _killer, ctx) do
    run = run(ctx)

    cond do
      run.step == @eggs and guid == run.egg ->
        {cube(ctx, @first_cube, at) ++ [done(@eggs)], %{run | egg: nil}}

      run.step == @waves and guid in Context.spawned(ctx, :wave) ->
        wave_death(ctx, run, guid, at)

      run.step == @ravager and unit[:creature_id] == @giant ->
        [done(@ravager)]

      true ->
        :ok
    end
  end

  # The next wave comes when the last of this one is dead: the recordings' pauses are their players' own (some 70 s for
  # all five at level 50, three minutes at level 28).
  defp wave_death(ctx, run, guid, at) do
    left =
      Enum.count(
        Context.spawned(ctx, :wave),
        &(&1 != guid and match?(%{alive?: true}, Context.creature(ctx, &1)))
      )

    cond do
      left > 0 -> :ok
      run.wave == length(waves()) -> {cube(ctx, @second_cube, at) ++ [done(@waves)], run}
      true -> [{:timer, :wave, @wave_pause_ms}]
    end
  end

  # The console's memory game (Spell4 48509). It opens the other wing whether it is won or lost; the console says which.
  @impl true
  def on_interaction_answer(_guid, 48_509, answer, ctx) when answer in [:succeeded, :failed] do
    if run(ctx).step == @access do
      text = if answer == :succeeded, do: 454_698, else: 454_681

      say(ctx, {:creature_id, 49_272}, text, nil) ++
        [{:door, {:creature_id, @locked_door}, :open}, done(@access)]
    else
      :ok
    end
  end

  def on_interaction_answer(_guid, _spell4_id, _answer, _ctx), do: :ok

  @impl true
  def on_activate(_player, %{creature_id: id}, :activate, ctx) do
    case {id, run(ctx).step} do
      {49_273, @programming} -> [done(@programming)]
      {49_274, @deactivate} -> [{:despawn, {:creature_id, @field}}, done(@deactivate)]
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, _ctx),
    do:
      {[{:cancel_timers}, {:despawn, {:spawned, :drusera}}, {:despawn, {:spawned, :avatar}}],
       fresh()}

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer(:check, _data, ctx) do
    run = run(ctx)
    {actions, run} = look(run.step, ctx, run)
    {care, run} = care(ctx, run)
    again = if run.step, do: [{:timer, :check, @check_ms}], else: []
    {actions ++ care ++ hunt(ctx, run) ++ again, run}
  end

  def on_timer(:scene, {at, [{_ms, :wave} | rest]}, _ctx),
    do: [{:timer, :wave, 1} | next(at, rest)]

  def on_timer(:scene, {at, [{_ms, beat} | rest]}, ctx), do: beat(beat, ctx) ++ next(at, rest)

  def on_timer(:beams, _data, _ctx) do
    beams =
      for {from, to} <- @beams,
          do: {:cast, {:spawned, {:laser, :from, from}}, @beam, {:spawned, {:laser, :to, to}}}

    beams ++ [{:timer, :beams, @beam_ms}]
  end

  def on_timer(:pods, turn, _ctx) do
    {unit, ms} = Enum.at(@pod_turns, turn)

    [{:despawn, {:spawned, :in_pod}}] ++
      for(at <- @pods, do: {:spawn, unit, at, tag: :in_pod, keep_height: true}) ++
      [
        {:set_flags, {:spawned, :in_pod}, %{passive: true, invulnerable: true, stationary: true}},
        {:timer, :pods, ms, rem(turn + 1, length(@pod_turns))}
      ]
  end

  def on_timer(:hall_door, _data, ctx), do: [{:door, hall_door(ctx), :open}]

  def on_timer(:stuck, _data, ctx),
    do: if(run(ctx).step == @clear, do: beat({:call, 546_027}, ctx), else: :ok)

  def on_timer(:wave, _data, ctx) do
    run = run(ctx)

    case {run.step, Enum.at(waves(), run.wave)} do
      {@waves, [_ | _] = kinds} ->
        call =
          case run.wave do
            2 -> 448_319
            4 -> 448_320
            _ -> random(@calls)
          end

        eggs = Context.creatures(ctx, 49_589) |> Enum.map(& &1.position) |> Enum.shuffle()

        spawns =
          for {kind, n} <- Enum.with_index(kinds),
              do:
                {:spawn, kind, Enum.at(eggs, n) || marker(@second_room_at),
                 tag: :wave, aggro: true}

        # (they come from any egg of the room, up to 60 m away, and must not turn back half way: the next wave waits
        # for the last of them)
        quiet = [
          {:set_flags, {:spawned, :wave}, %{no_loot: true, no_experience: true}},
          {:set_leash, {:spawned, :wave}, @wave_leash}
        ]

        {[{:talking_head, :players, {:text, call, @drusera}} | spawns] ++ quiet,
         %{run | wave: run.wave + 1}}

      _ ->
        :ok
    end
  end

  # Out: the event is over, and each player with the open quest has explored the lab. The pod itself takes each of them
  # out when they step on it (`exo-lab-x39:exit` in eldan_teleporters.json).
  def on_timer(:out, _data, ctx) do
    accepted = QuestLog.state(:accepted)

    credit =
      for %{guid: guid} <- Context.players(ctx),
          {quest, objective} <- [{8872, 15_945}, {8873, 15_942}],
          Context.quest_state(ctx, guid, quest) == accepted,
          do: {:advance_objective, guid, objective, 1}

    credit ++ [done(@flee)]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The waves are after the players, also after one who has died and comes back: who stands idle goes for the nearest.
  defp hunt(ctx, %{step: @waves}),
    do: [{:engage, {:spawned, :wave}, Enum.map(Context.players(ctx), & &1.guid)}]

  defp hunt(_ctx, _run), do: []

  # She heals a player in a fight who is hurt (Spell4 47532: 15 %, 15 m, every 3 s), with a word in a bubble (2:50 of
  # FD5bjh9uK10). At which share of their health is our choice.
  defp care(ctx, run) do
    with [she | _] <- Context.spawned(ctx, :drusera),
         %{position: at} <- Context.creature(ctx, she),
         true <- run.heal_at == nil or Context.now(ctx) >= run.heal_at,
         %{guid: guid} <-
           Enum.find(
             Context.players_in_range(ctx, at, 15.0),
             &(Context.in_combat?(ctx, &1.guid) and hurt?(&1))
           ) do
      {[{:cast, she, @heal, guid}, {:say, she, {:line, random(@heal_words)}}],
       %{run | heal_at: Context.now(ctx) + @heal_ms}}
    else
      _ -> {[], run}
    end
  end

  defp hurt?(player), do: player.health_pct < 60

  # What waits for a player to come near: a word, or the step itself.
  defp look(step, ctx, run) do
    {actions, run} = welcome(@welcomes[step], ctx, run)

    case @arrivals[step] do
      nil when step == @leave -> parting(ctx, run, actions)
      {place, range} -> {actions ++ if(near?(ctx, place, range), do: [done(step)], else: []), run}
      nil when step == @flee -> {actions ++ flight(ctx, run), called(ctx, run)}
      nil -> {actions, run}
    end
  end

  # At the way out she is found: the scene plays for everybody, her two lines in it, and the step ends with it.
  defp parting(ctx, run, actions) do
    if :found in run.met or not near?(ctx, @way_out, 10.0) do
      {actions, run}
    else
      # (the hall's iris is shut behind her while the scene plays, and open again after it)
      door = [
        {:door, hall_door(ctx), :close},
        {:timer, :hall_door, ExoLabX39Ravager.duration_ms()}
      ]

      # The scene has its own Ravager in the place of the hall's, who is back when the step is done, also for a player who
      # skips the scene (`opens(@ravager, ...)`).
      away = {:hide_from, :players, {:creature_id, @giant}}
      scene = [away, {:cinematic, :players, ExoLabX39Ravager} | door] ++ play(:found)
      {actions ++ scene, %{run | met: MapSet.put(run.met, :found)}}
    end
  end

  defp welcome({scene, place, range}, ctx, run) do
    if scene not in run.met and near?(ctx, place, range),
      do: {play(scene), %{run | met: MapSet.put(run.met, scene)}},
      else: {[], run}
  end

  defp welcome(nil, _ctx, run), do: {[], run}

  # The flight ends on the teleporter's ramp, for everybody: the quest's last step is done before the pod takes them.
  defp flight(ctx, run) do
    call =
      if :last_call not in run.met and near?(ctx, @at_wall, 25.0),
        do: [{:talking_head, :players, {:text, random(@last_calls), @drusera}}],
        else: []

    if near?(ctx, @pod, 12.0), do: [{:timer, :out, 1}], else: call
  end

  defp called(ctx, run),
    do:
      if(near?(ctx, @at_wall, 25.0), do: %{run | met: MapSet.put(run.met, :last_call)}, else: run)

  defp near?(ctx, place, range), do: Context.players_in_range(ctx, marker(place), range) != []

  # -- scenes -----------------------------------------------------------------------------------------------------

  # One scene at a time: a player who is quicker than the talk gets the next step's.
  defp play(scene), do: next(0, Map.fetch!(@scenes, scene))

  defp next(_at, []), do: []
  defp next(at, [{ms, _beat} | _] = beats), do: [{:timer, :scene, max(ms - at, 1), {ms, beats}}]

  # [NPC Say] and a bubble, as the recordings' chat has it, with the gesture the text names.
  # The world is hidden while the scene plays: the figure of hers that is in it speaks.
  defp beat({:say, :in_the_scene, text}, ctx) do
    for %{guid: guid} <- Context.players(ctx) do
      {:packet, guid, Lines.spoken(ExoLabX39Ravager.drusera_id(guid), @drusera_name, text)}
    end
  end

  defp beat({:say, who, text}, ctx), do: say(ctx, unit(who), text, name(who, text))
  defp beat({:go, who, place}, _ctx), do: [{:move_to, unit(who), marker(place), @pace}]
  defp beat({:come, who, place}, _ctx), do: come(who, place)
  defp beat({:gone, who}, _ctx), do: [{:despawn, unit(who)}]
  defp beat({:cast, who, spell, at}, _ctx), do: [{:cast, unit(who), spell, unit(at)}]
  defp beat({:aura, who, spell}, _ctx), do: [{:apply_aura, unit(who), spell}]

  defp beat({:pack, kinds}, _ctx) do
    for {kind, n} <- Enum.with_index(kinds),
        do: {:spawn, kind, {:around, unit(:drusera), 6.0, n * 2.1}, tag: :ambush, aggro: true}
  end

  defp beat({:call, text}, _ctx), do: [{:talking_head, :players, {:text, text, @drusera}}]
  defp beat({:done, step}, _ctx), do: [done(step)]

  # For as long as the unit is in view: `{:visual_effect, ...}` is a little scene of its own, over after four seconds.
  defp beat({:held_down, kind}, ctx) do
    effects =
      for %{guid: unit} <- Context.creatures(ctx, kind),
          effect <- ExoLabX39Ravager.held_down(),
          do: %{effect_id: Cinematic.next_id(), unit_id: unit, visual_effect_id: effect}

    [{:packet, :players, %ServerSpellVisualListAdd{effects: effects}}]
  end

  # Each player reads it with their own name in it.
  defp say(ctx, who, text, name),
    do: Enum.flat_map(Context.players(ctx), &Lines.say(ctx, &1.guid, who, text, name))

  # The lab's guard speaks as "X39 Security Avatar" first and as "The Caretaker" once he is himself.
  defp name(:avatar, text) when text != 452_162, do: 452_143
  defp name(_who, _text), do: nil

  defp done(step), do: {:public_event, :advance, @event, step, 1}

  defp random([]), do: nil
  defp random(list), do: Enum.random(list)

  # Both units of a datacube; each player is shown the one that is theirs.
  defp cube(ctx, step, at) do
    {lore, plain, _id} = @cubes[step]

    spawns =
      for unit <- [lore, plain], do: {:spawn, unit, at, tag: {:cube, unit}, keep_height: true}

    spawns ++ for(player <- Context.players(ctx), do: hide_cube(player, step))
  end

  # The one of the two that is not theirs: also for a player who comes in when they stand already.
  defp hide_cube(%{guid: guid, character_id: character}, step) do
    {lore, plain, id} = @cubes[step]
    known? = Datacubes.has?(PlayerCache.datacubes(character), :datacube, id)
    {:hide_from, guid, {:spawned, {:cube, if(known?, do: lore, else: plain)}}}
  end

  defp come(who, place) do
    [
      {:spawn, creature(who), marker(place), tag: who, yaw: yaw(place), keep_height: true},
      {:set_flags, unit(who), %{passive: true, invulnerable: true}}
    ]
  end

  defp unit({:creature_id, _} = who), do: who
  defp unit(who), do: {:spawned, who}
  defp creature(:drusera), do: @drusera
  defp creature(:avatar), do: @avatar

  defp run(ctx), do: Context.state(ctx) || fresh()

  defp marker(id), do: place(id).position
  defp yaw(id), do: elem(place(id).rotation, 0)

  defp place(id) do
    {:ok, place} = Teleport.world_location(id)
    place
  end

  defmodule Flame do
    @moduledoc "The sterilizer's flame (Spell4 47275): each of its pulses tells the map script what it reached."
    use BezgelorWorld.Script, spell: [47_275]

    @impl true
    def on_cast(_player, _spell4_id, targets, _ctx), do: [{:signal, :map, :flame, targets}]
  end
end
