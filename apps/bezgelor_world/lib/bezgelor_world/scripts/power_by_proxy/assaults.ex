defmodule BezgelorWorld.Scripts.PowerByProxy.Assaults do
  @moduledoc """
  The last part of "Power by Proxy": the event's objectives

    * 2289 "Witness the Darkening Skies": the sky turns, the Entity takes Elder Grazerguard, who stands as Elder Murderguard;
    * 2242, 2244 and 2287 "Prepare for the assault" (timers of 10, 20 and 20 s, the event's own), in the first of which
      Drusera gives her blessing (58680: gold armour, and a bar with Wind Blast, Propelling Pillar and Empowering Blaze) and is gone;
    * 2243, 2246 and 2288 "Defeat the Entity's minions", each done when the last enemy is dead;
    * 2245 "Listen to Drusera", and 2247 "Return to Nexus" by the Escape Rift (54352) she opens on the plateau.

  An assault is one crowd that fills up over half a minute, whatever has been killed by then (`@assaults`), and it has two
  sources, as in the recordings: Corruption Beam (60650) takes one of the villagers or guardians, whose corrupted likeness
  stands in its place a second later; and the Strain walk in from the rim. A creature fights players only, so the enemies
  go for the nearest player on the village's ground (WorldLocation2 45364, its radius) and wait there while there is none.

  Units, spells, lines, the timers and that ground are the client's; the clock, the numbers at once and who comes in which
  assault are read off the recordings. Each line-up is ours, and so is the rest: docs/design/designed-values.md, "Power by
  Proxy".
  """

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy
  alias BezgelorWorld.Scripts.PowerByProxy.{Gardens, Village}

  import PowerByProxy, only: [advance: 1, line: 2, message: 2, open?: 2]

  @dark_skies 2289
  @first_prepare 2242
  @first_defeat 2243
  @second_prepare 2244
  @second_defeat 2246
  @third_prepare 2287
  @third_defeat 2288
  @listen 2245
  @return 2247

  # Each quest's "Learn more about Drusera", which is this whole chapter.
  @learned %{9086 => 16_420, 9089 => 16_426}

  # Drusera Blessing - DruseraGivesPower.
  @blessing 58_680
  # What she casts at the player for it (Drusera Blast - w2967 - Flavor, 2 s), its visuals only.
  @her_cast 59_226
  # W2967 - Corruption Beam.
  @beam 60_650
  # W2967 - Escape Rift, and its place on the plateau (45347).
  @rift 54_352
  @rift_place {-248.62, -878.23, 332.33}
  @rift_yaw 3.482

  # Whom the beam takes, and what stands there after it.
  @corrupted %{
    # Elder Grazerguard, Elder Murderguard
    53_764 => 54_350,
    # Leaf Guardian, Corruption Leaf Giant
    53_260 => 54_262,
    # Stone Guardian, Corrupted Stone Guardian
    53_265 => 54_249,
    # Grazer Guardian Villager, Corrupted Grazer Guardian
    53_988 => 53_488,
    # Dawngrazer, Steamglider, Frizlet, Jabbit
    53_762 => 53_128,
    53_264 => 53_125,
    53_263 => 53_121,
    53_763 => 53_157
  }
  @villagers Map.keys(@corrupted)

  # Where a fight goes on (WorldLocation2 45364, radius 72.1): the whole village up to the gardens.
  @ground {-242.91, -878.23, 342.97}
  @ground_m 72.1

  # -- what is ours or read off a recording to a second or two, in one place ------------------------------

  # VisualEffect 42499: WorldSky 580 "Grimvault_SZ_Entity", dark purple, until it is ended.
  @dark_sky 42_499

  # The skies: the Elder is taken, the step is over.
  @elder_taken_ms 4_000
  @skies_ms 8_000
  # In the first preparation: her cast, the blessing two seconds later, and she is gone.
  @she_casts_ms 3_000
  @blessing_ms 5_000
  @she_leaves_ms 9_000

  # From the beam to the corrupted unit, and until that one goes for a player.
  @beam_ms 1_000
  @rises_ms 1_500
  @walk_speed 7.0
  # Without a look at the zone for this long nobody was in the instance, and an assault's clock stood still.
  @nobody_here_ms 3_000
  # An enemy follows a player to anywhere on the ground, from any side of it.
  @leash_m 150.0

  # Three sides the Strain come from, 60 m from the middle, each place with its way up onto the plateau, in turn. The
  # far points of the client's rows lie on these sides (42432, 42080 SW; 42433 N; 42434 NE).
  @sides %{
    north: [
      {{-238.0, -880.5, 285.0},
       [{-239.6, -880.62, 303.3}, {-240.9, -880.22, 318.2}, {-241.4, -878.24, 324.2}]},
      {{-250.0, -880.5, 284.0},
       [{-250.0, -880.62, 303.8}, {-247.4, -880.2, 318.5}, {-246.4, -878.24, 324.4}]}
    ],
    southwest: [
      {{-293.5, -880.38, 378.0},
       [{-275.9, -880.62, 366.1}, {-263.6, -880.06, 357.5}, {-258.7, -878.23, 354.0}]},
      {{-300.0, -880.5, 366.5},
       [{-280.7, -880.62, 356.8}, {-266.6, -880.01, 351.7}, {-260.9, -878.23, 349.6}]}
    ],
    east: [
      {{-196.5, -880.81, 381.5},
       [{-212.4, -880.62, 368.9}, {-223.9, -880.34, 359.2}, {-228.5, -878.23, 355.4}]},
      {{-187.0, -880.66, 372.5},
       [{-207.8, -880.62, 361.9}, {-221.0, -880.39, 354.9}, {-226.3, -878.23, 352.1}]}
    ],
    # The second assault's late six: WorldLocation2 45406 to 45411.
    rim: [
      {{-210.03, -880.62, 290.77},
       [{-239.6, -880.62, 303.3}, {-240.9, -880.22, 318.2}, {-241.4, -878.24, 324.2}]},
      {{-209.36, -880.62, 294.96},
       [{-239.6, -880.62, 303.3}, {-240.9, -880.22, 318.2}, {-241.4, -878.24, 324.2}]},
      {{-208.67, -880.76, 299.8},
       [{-239.6, -880.62, 303.3}, {-240.9, -880.22, 318.2}, {-241.4, -878.24, 324.2}]},
      {{-276.3, -880.62, 288.54},
       [{-250.0, -880.62, 303.8}, {-247.4, -880.2, 318.5}, {-246.4, -878.24, 324.4}]},
      {{-269.7, -880.5, 284.69},
       [{-250.0, -880.62, 303.8}, {-247.4, -880.2, 318.5}, {-246.4, -878.24, 324.4}]},
      {{-273.02, -880.62, 286.59},
       [{-250.0, -880.62, 303.8}, {-247.4, -880.2, 318.5}, {-246.4, -878.24, 324.4}]}
    ]
  }

  @stone 53_265
  @leaf 53_260
  @grazer 53_988
  @dawngrazer 53_762
  @steamglider 53_264
  @frizlet 53_263
  @jabbit 53_763
  @invader 53_159
  @crawler 53_160
  @mauler 53_164
  @corruptor 53_168

  # The assaults: how long the players prepare, who comes out of the buildings in that time, to be there for the beam,
  # what the Entity says in the preparation and in the assault (messages, ms), and who comes when: ms from the start of
  # the assault (before it: in the preparation), whom the beam takes or which of the Strain comes from where, and its level.
  @assaults %{
    1 => %{
      prepare: @first_prepare,
      defeat: @first_defeat,
      prepare_ms: 10_000,
      arrive: [@grazer],
      warns: [],
      threatens: [{6903, 4_000}, {6904, 14_000}, {6905, 24_000}],
      line_up: [
        {-1_000, @stone, 39},
        {-500, @leaf, 40},
        {1_000, @steamglider, 40},
        {1_500, @steamglider, 40},
        {2_000, @frizlet, 40},
        {2_500, {@crawler, :north}, 39},
        {3_000, {@invader, :north}, 36},
        {4_000, @grazer, 40},
        {8_000, {@crawler, :southwest}, 38},
        {8_000, {@invader, :southwest}, 38},
        {11_000, @steamglider, 40},
        {13_000, @frizlet, 40},
        {14_000, {@invader, :north}, 37},
        {20_000, @stone, 39},
        {22_000, {@crawler, :east}, 40},
        {24_000, {@invader, :east}, 38},
        {26_000, {@crawler, :north}, 39}
      ]
    },
    2 => %{
      prepare: @second_prepare,
      defeat: @second_defeat,
      prepare_ms: 20_000,
      arrive: [@stone, @stone],
      warns: [{6893, 1_000}],
      threatens: [{6894, 4_000}],
      line_up: [
        {-5_000, @leaf, 40},
        {-2_000, @stone, 40},
        {1_000, @dawngrazer, 40},
        {1_500, {@crawler, :north}, 39},
        {2_000, {@invader, :north}, 37},
        {3_000, @steamglider, 40},
        {4_000, @frizlet, 40},
        {5_000, @jabbit, 40},
        {9_000, {@crawler, :southwest}, 38},
        {9_000, {@invader, :southwest}, 38},
        {12_000, {@corruptor, :north}, 40},
        {18_000, @stone, 39},
        {19_000, @dawngrazer, 40},
        {20_000, @steamglider, 40},
        {21_000, @frizlet, 40},
        {22_000, @jabbit, 40},
        {24_000, {@corruptor, :east}, 38},
        {25_000, {@crawler, :east}, 40},
        {26_000, {@invader, :east}, 36},
        {28_000, {@crawler, :east}, 39},
        {29_000, {@invader, :north}, 38},
        {30_000, @steamglider, 40},
        {73_000, {@crawler, :rim}, 39},
        {73_000, {@invader, :rim}, 37},
        {73_000, {@crawler, :rim}, 38},
        {73_000, {@invader, :rim}, 38},
        {73_000, {@crawler, :rim}, 40},
        {73_000, {@invader, :rim}, 36}
      ]
    },
    3 => %{
      prepare: @third_prepare,
      defeat: @third_defeat,
      prepare_ms: 20_000,
      arrive: [@leaf, @grazer, @grazer, @steamglider, @jabbit, @jabbit],
      warns: [{6895, 1_000}],
      threatens: [{6896, 4_000}],
      line_up: [
        {-8_000, {@crawler, :north}, 39},
        {-6_000, {@invader, :north}, 37},
        {-4_000, @leaf, 40},
        {-3_000, @steamglider, 40},
        {-2_000, @grazer, 40},
        {3_000, @dawngrazer, 40},
        {4_000, @jabbit, 40},
        {10_000, {@crawler, :southwest}, 38},
        {10_000, {@invader, :southwest}, 38},
        {13_000, {@mauler, :north}, 38},
        {14_000, @grazer, 40},
        {15_000, @dawngrazer, 40},
        {16_000, @steamglider, 40},
        {17_000, @jabbit, 40},
        {18_000, {@invader, :east}, 36},
        {19_000, {@crawler, :east}, 40},
        {24_000, {@corruptor, :east}, 38},
        {27_000, @dawngrazer, 40},
        {30_000, @steamglider, 40},
        {33_000, {@invader, :north}, 38}
      ]
    }
  }

  # In front of the three buildings, in turn (WorldLocation2 47592 to 47606, on the map's own ground).
  @at_the_buildings [
    {-201.78, -880.25, 309.56},
    {-233.39, -880.71, 394.75},
    {-291.87, -880.75, 323.16},
    {-197.37, -880.46, 317.21},
    {-242.45, -880.75, 393.91},
    {-288.02, -880.72, 316.53},
    {-192.85, -880.62, 324.32},
    {-250.01, -880.72, 394.45},
    {-284.35, -880.75, 309.67}
  ]

  # Listening: Drusera's two messages, and its end. The rift stands before the last one.
  @the_villagers_are_dead [{6690, 1_000}, {6691, 11_000}]
  @listen_ms 14_000
  @get_out_of_there {6692, 5_000}

  # "I'm sorry, but I have to leave you... Take what powers I can give you ..."
  @farewell 519_144

  def blessing, do: @blessing
  def rift, do: @rift
  def rift_place, do: @rift_place
  def assaults, do: @assaults
  def corrupted, do: @corrupted
  def sides, do: @sides
  def buildings, do: @at_the_buildings
  def dark_sky, do: @dark_sky

  @doc "Every Creature2 that fights in the assaults."
  def enemies, do: Map.values(@corrupted) ++ [@invader, @crawler, @mauler, @corruptor]

  @doc """
  The state of a run's start.

  `dark`: has the sky turned? `under`: the players who have been shown it. `blessed`: is Drusera's blessing given?
  `assault`: the number of the assault under way or prepared, `began`: when its preparation did (as the check saw it),
  `looked`: when the last check was, `to_come`: what is left of its line-up. `taken`: the units under the beam. `came`: how many enemies have come;
  `enemies`: from when on each of them, by that number, goes for the players (`:never`: only when hit). `over`: is the
  last assault won? `credited`: the players whose quest that has been counted for.
  """
  def new,
    do: %{
      dark: false,
      under: MapSet.new(),
      blessed: false,
      assault: nil,
      began: nil,
      looked: nil,
      to_come: [],
      taken: MapSet.new(),
      came: 0,
      enemies: %{},
      over: false,
      credited: MapSet.new()
    }

  @doc "Is the run finished, so that nothing is to be started any more?"
  def over?(state), do: state.assaults.over

  @doc "The gift whose bar the open step needs, or nil: her blessing, from when she gives it to the last assault's end."
  def wanted(state) do
    fighting? =
      Enum.any?(@assaults, fn {_, a} -> open?(state, a.prepare) or open?(state, a.defeat) end)

    if state.assaults.blessed and fighting?, do: @blessing
  end

  @doc "A player has left the zone: the sky is shown again, and the quest looked at again, on the way back in."
  def left(guid, state) do
    %{under: under, credited: credited} = state.assaults

    assaults(state, %{
      under: MapSet.delete(under, guid),
      credited: MapSet.delete(credited, guid)
    })
  end

  # -- the steps -----------------------------------------------------------------------------------------------

  @doc "A step of the event opened, counted or closed: `{actions, state}`."
  def step(id, status, count, state)

  # (`Gardens.step/4` has put Drusera in the square; the dancers stop, and are villagers like the others)
  def step(@dark_skies, :active, 0, state) do
    dancers =
      for {{x, _, z} = at, n} <- Enum.with_index(Gardens.dance_floor()) do
        {mx, _, mz} = Village.centre()
        villager(Enum.at([@steamglider, @frizlet], rem(n, 2)), at, :math.atan2(x - mx, z - mz))
      end

    {[{:despawn, {:spawned, :dancers}} | dancers] ++
       [
         peaceful(),
         {:timer, {:assaults, :elder_taken}, @elder_taken_ms},
         {:timer, {:advance, @dark_skies}, @skies_ms}
       ], assaults(state, %{dark: true})}
  end

  for {n, a} <- @assaults do
    def step(unquote(a.prepare), :active, 0, state) do
      assault = @assaults[unquote(n)]
      messages = for {id, ms} <- assault.warns, do: message(id, ms)

      {arrive(assault.arrive) ++ messages ++ farewell(unquote(n)),
       assaults(state, %{
         assault: unquote(n),
         began: nil,
         to_come: assault.line_up,
         dark: true
       })}
    end

    def step(unquote(a.defeat), :active, 0, state),
      do: {for({id, ms} <- @assaults[unquote(n)].threatens, do: message(id, ms)), state}
  end

  # "The villagers are dead. Everyone... all dead.": those the beam has not taken fall as well.
  def step(@listen, :active, 0, state) do
    left = for id <- @villagers, do: {:creature_id, id}
    messages = for {id, ms} <- @the_villagers_are_dead, do: message(id, ms)

    {[
       {:set_flags, left, %{invulnerable: false, no_loot: true}},
       {:kill, left},
       {:timer, {:advance, @listen}, @listen_ms} | messages
     ], assaults(state, %{assault: nil, to_come: []})}
  end

  def step(@return, :active, 0, state) do
    {id, ms} = @get_out_of_there

    {[{:spawn, @rift, @rift_place, yaw: @rift_yaw, tag: :rift}, message(id, ms)],
     assaults(state, %{over: true})}
  end

  def step(_id, _status, _count, state), do: {[], state}

  defp farewell(1),
    do: [
      line(@farewell, 1_000),
      {:timer, {:assaults, :she_casts}, @she_casts_ms},
      {:timer, {:assaults, :blessing}, @blessing_ms},
      {:timer, {:assaults, :she_leaves}, @she_leaves_ms}
    ]

  defp farewell(_n), do: []

  defp arrive(creatures) do
    for {creature, {x, _, z} = at} <- Enum.zip(creatures, @at_the_buildings) do
      {mx, _, mz} = Village.centre()
      villager(creature, at, :math.atan2(x - mx, z - mz))
    end ++ [peaceful()]
  end

  # (the tag of the village's own, `Village`)
  defp villager(creature, at, yaw),
    do: {:spawn, creature, at, yaw: yaw, level: 40, tag: :villagers}

  defp peaceful, do: {:set_flags, {:spawned, :villagers}, %{invulnerable: true, passive: true}}

  # -- twice a second --------------------------------------------------------------------------------------------

  @doc """
  The sky is dark for everybody; who is due comes; the enemies go for the players; an assault whose last enemy is dead
  is won; and once all three are, the quest of everybody here is done.
  """
  def check(players, state, ctx) do
    {sky, state} = sky(players, state)
    {fight, state} = fight(players, state, ctx)
    {credit, state} = credit(players, state, ctx)
    {sky ++ fight ++ credit, state}
  end

  defp sky(players, %{assaults: %{dark: true, under: under}} = state) do
    new = for %{guid: guid} <- players, not MapSet.member?(under, guid), do: guid

    {for(guid <- new, do: {:visual_effect, guid, @dark_sky}),
     assaults(state, %{under: Enum.into(new, under)})}
  end

  defp sky(_players, state), do: {[], state}

  defp fight(players, %{assaults: %{enemies: enemies}} = state, ctx) do
    now = Context.now(ctx)
    state = clock(state, now)
    alive = alive(enemies, ctx)
    {come, state} = come(alive, state, ctx, now)
    {engage(alive, players, now) ++ come, state}
  end

  # Whoever was due while the instance stood empty does not come all at once when somebody is back.
  defp clock(%{assaults: %{began: began, looked: looked}} = state, now)
       when is_integer(began) and is_integer(looked) and now - looked > @nobody_here_ms,
       do: assaults(state, %{began: began + now - looked, looked: now})

  defp clock(state, now), do: assaults(state, %{looked: now})

  # The enemies alive: `{unit, from when on it goes for the players}`.
  defp alive(enemies, ctx) do
    for {n, ready} <- enemies,
        guid <- Context.spawned(ctx, {:enemy, n}),
        %{alive?: true} = unit <- [Context.creature(ctx, guid)],
        do: {unit, ready}
  end

  defp engage(alive, players, now) do
    idle = for {%{ai_state: :idle} = unit, ready} <- alive, ready?(ready, now), do: unit.guid
    near = for p <- players, Context.distance(p.position, @ground) <= @ground_m, do: p.guid
    if idle == [] or near == [], do: [], else: [{:engage, idle, near}]
  end

  defp ready?(:never, _now), do: false
  defp ready?(ready, now), do: now >= ready

  # Who is due, and the end of the assault. With nobody left to fight, whoever is next comes at once.
  defp come(_alive, %{assaults: %{assault: nil}} = state, _ctx, _now), do: {[], state}

  defp come(alive, %{assaults: %{began: nil}} = state, ctx, now),
    do: come(alive, assaults(state, %{began: now}), ctx, now)

  defp come(alive, %{assaults: %{assault: n, began: began} = a} = state, ctx, now) do
    %{prepare_ms: prepare_ms, defeat: defeat} = @assaults[n]
    fighting? = open?(state, defeat)
    nobody? = alive == [] and MapSet.size(a.taken) == 0
    at = now - began - prepare_ms

    case a.to_come do
      [] ->
        {if(fighting? and nobody?, do: [advance(defeat)], else: []), state}

      [{next, _, _} | _] when fighting? and nobody? and next > at ->
        come(alive, assaults(state, %{began: now - next - prepare_ms}), ctx, now)

      to_come ->
        {due, rest} = Enum.split_while(to_come, fn {ms, _, _} -> ms <= at end)

        Enum.reduce(due, {[], assaults(state, %{to_come: rest})}, fn {_, who, level}, acc ->
          one(who, level, acc, ctx, now)
        end)
    end
  end

  defp one({strain, side}, level, {actions, state}, _ctx, now) do
    # (each side's places in turn)
    places = @sides[side]
    {at, way} = Enum.at(places, rem(state.assaults.came, length(places)))
    ready = now + walk_ms([at | way])
    {comes, n, state} = enemy(strain, at, facing(at, hd(way)), level, ready, state)
    {actions ++ comes ++ [{:move_path, {:spawned, {:enemy, n}}, way, @walk_speed}], state}
  end

  defp one(villager, level, {actions, state}, ctx, now) do
    case nearest(villager, state, ctx) do
      nil ->
        at = Enum.at(@at_the_buildings, rem(state.assaults.came, length(@at_the_buildings)))
        yaw = facing(at, Village.centre())

        {comes, state} = turned(villager, at, yaw, level, state, now)
        {actions ++ comes, state}

      unit ->
        {beam, state} = beam(unit, level, state)
        {actions ++ beam, state}
    end
  end

  # Whom the beam takes: of the kind, the nearest to the middle that it is not on already.
  defp nearest(villager, state, ctx) do
    ctx
    |> Context.creatures(villager)
    |> Enum.reject(&MapSet.member?(state.assaults.taken, &1.guid))
    |> Enum.min_by(&Context.distance(&1.position, @ground), fn -> nil end)
  end

  defp beam(unit, level, state) do
    # (what stands there then, should the unit be gone)
    data = %{
      creature: unit.creature_id,
      position: unit.position,
      rotation: unit.rotation,
      level: level
    }

    {[
       {:cast, unit.guid, @beam, unit.guid, visual_only: true},
       {:timer, {:assaults, {:taken, unit.guid}}, @beam_ms, data}
     ], assaults(state, %{taken: MapSet.put(state.assaults.taken, unit.guid)})}
  end

  # What stands there after the beam.
  defp turned(villager, at, yaw, level, state, now) do
    if villager == Village.elder() do
      # He stands there and does nothing until he is hit; then he fights with all he has.
      {comes, n, state} = enemy(@corrupted[villager], at, yaw, level, :never, state)
      flags = %{passive: true, own_abilities: true}
      {comes ++ [{:set_flags, {:spawned, {:enemy, n}}, flags}], state}
    else
      {comes, _n, state} =
        enemy(@corrupted[villager], at, yaw, level, now + @rises_ms, state)

      {comes, state}
    end
  end

  # An enemy comes, by its number, and goes for the players from `ready` on.
  defp enemy(creature, at, yaw, level, ready, state) do
    n = state.assaults.came
    who = {:spawned, {:enemy, n}}

    {[
       {:spawn, creature, at, yaw: yaw, level: level, tag: {:enemy, n}},
       {:set_leash, who, @leash_m}
     ], n, assaults(state, %{came: n + 1, enemies: Map.put(state.assaults.enemies, n, ready)})}
  end

  defp walk_ms(points) do
    points
    |> Enum.zip(tl(points))
    |> Enum.map(fn {a, b} -> Context.distance(a, b) end)
    |> Enum.sum()
    |> then(&round(&1 / @walk_speed * 1000))
  end

  # (forward is (-sin yaw, -cos yaw))
  defp facing({x, _, z}, {tx, _, tz}), do: :math.atan2(x - tx, z - tz)

  # Everybody here has seen the chapter through, also who comes back after its end.
  defp credit(players, %{assaults: %{over: true, credited: credited}} = state, ctx) do
    accepted = QuestLog.state(:accepted)

    due =
      for %{guid: guid} <- players,
          not MapSet.member?(credited, guid),
          {quest, objective} <- @learned,
          Context.quest_state(ctx, guid, quest) == accepted,
          do: {guid, objective}

    {for({guid, objective} <- due, do: {:advance_objective, guid, objective, 1}),
     assaults(state, %{credited: Enum.into(due, credited, &elem(&1, 0))})}
  end

  defp credit(_players, state, _ctx), do: {[], state}

  # -- timers -----------------------------------------------------------------------------------------------------------

  @doc false
  def timer(:elder_taken, _data, ctx, state) do
    case nearest(Village.elder(), state, ctx) do
      nil ->
        {at, yaw} = Village.elder_place()
        turned(Village.elder(), at, yaw, 40, state, Context.now(ctx))

      unit ->
        beam(unit, 40, state)
    end
  end

  def timer({:taken, guid}, data, ctx, state) do
    unit = Context.creature(ctx, guid) || data
    {yaw, _, _} = unit.rotation
    state = assaults(state, %{taken: MapSet.delete(state.assaults.taken, guid)})

    {comes, state} =
      turned(data.creature, unit.position, yaw, data.level, state, Context.now(ctx))

    {[{:despawn, guid} | comes], state}
  end

  def timer(:she_casts, _data, ctx, state) do
    case Context.players(ctx) do
      [player | _] ->
        {[
           {:face, {:spawned, :drusera}, player.position},
           {:cast, {:spawned, :drusera}, @her_cast, player.guid, visual_only: true}
         ], state}

      [] ->
        {[], state}
    end
  end

  def timer(:blessing, _data, _ctx, state), do: {[], assaults(state, %{blessed: true})}

  def timer(:she_leaves, _data, _ctx, state) do
    {[{:despawn, {:creature_id, Gardens.drusera_of_the_square()}}],
     put_in(state.village.drusera, :gone)}
  end

  def timer(_name, _data, _ctx, state), do: {[], state}

  # -- the way home -------------------------------------------------------------------------------------------------------

  @doc "A player used the unit `creature_id`: an Escape Rift, once the way home is open, is \"Return to Nexus\"."
  def used(@rift, state), do: if(open?(state, @return), do: [advance(@return)], else: [])
  def used(_creature_id, _state), do: []

  defp assaults(state, changes), do: %{state | assaults: Map.merge(state.assaults, changes)}
end
