defmodule BezgelorWorld.Scripts.PowerByProxy.Village do
  @moduledoc """
  The village of "Power by Proxy": the event's objectives

    * 2229 "Follow Drusera" from the chasm to the plateau: she leads, and waits for who falls behind;
    * 2225 "Witness the display of Genesis Prime powers": her villagers and Elder Grazerguard (53764);
    * 2232 a talk with her (type 17), then 2230 and 2280 "Create Village Guardians" from two shrubs (53257) and two
      boulders (53268) with Create Sentient Life (58856);
    * 2286 a talk with the Elder (type 17), 2231 Drusera's circle, and 2283 "Create Buildings for the villagers" (3)
      with Grow Building (58824), 11 s of work at a Creation Focal Point (53880);
    * 2233 a talk with the Elder (type 17), after which the gardens begin (`Gardens`).

  The buildings are the client's own map: three floors of exanite, each with six pillars at its back
  (PRP_Rock_ExanitePillar_Pillar_001, props that stand or lie below the ground). The unit "Moving Exanite Building Pillar -
  Door Based" (53534), bound to such a prop (`active_prop_id`), drives it as a door unit does a door: open, it is down.
  They are down from the start and rise while a player builds.

  Grow Building is one cast, not a channel: its base (38193) is of castMethod Normal, and the client reads the channel
  columns of its Spell4 row (11 s, a pulse each 250 ms) for a Channeled one alone (`BezgelorWorld.Spell.CastMethod`). So
  the 11 s are counted here, twice a second, for as long as its player stands in the circle.

  The Building Spell Safezone (56652) is a ring of 48 m (its model's radius times modelScale 2.4) round the plateau, and
  the client's message 6729 is for who leaves it. The recordings give the pauses to a second or two. The rest is ours
  and in docs/design/designed-values.md, "Power by Proxy".
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy

  import PowerByProxy,
    only: [advance: 1, cast_at: 2, done?: 2, drusera_at: 3, line: 2, message: 2, open?: 2]

  @follow 2229
  @witness 2225
  @learn 2232
  @shrubs 2230
  @boulders 2280
  @ask 2286
  @learn_building 2231
  @build 2283
  @ask_again 2233

  # Drusera "Post Chasm - Escort AI version".
  @drusera 53_761
  @elder 53_764
  @shrub 53_257
  @boulder 53_268
  @focal_point 53_880
  @building_pillar 53_534
  @dust 54_189
  @ring 56_652

  # Create Villagers - DruseraGivesPower, and its button "Create Sentient Life".
  @life_gift 58_853
  @life 58_856
  # Building Spell Bar - DruseraGivesPower, and its button "Grow Building".
  @building_gift 58_823
  @building 58_824

  # -- places ------------------------------------------------------------------------------------------

  # The middle of the plateau (WorldLocation2 42481) and her place on it (42088), looking at the middle.
  @centre {-243.09, -878.24, 343.15}
  @drusera_place {-230.65, -878.24, 343.69}
  @drusera_yaw 1.527
  # The Elder's (42320).
  @elder_place {-237.12, -878.24, 339.04}
  @elder_yaw 2.361

  # The road, leg by leg: over the open ground and down the Eldan stairs through the village's wall, the only gate on
  # this side (ours; the heights are the map's).
  @road_start {-100.0, -874.38, 176.0}
  @road_start_yaw -0.887
  @road [
    [
      {-108.0, -874.75, 184.0},
      {-116.0, -874.12, 192.0},
      {-124.0, -875.0, 200.0},
      {-132.0, -876.75, 208.0}
    ],
    [
      {-140.0, -877.75, 216.0},
      {-148.0, -878.88, 224.0},
      {-156.0, -880.38, 232.0},
      {-164.0, -880.5, 240.0}
    ],
    [
      {-172.0, -880.12, 247.0},
      {-180.0, -879.5, 254.0},
      {-188.0, -878.5, 260.0},
      {-196.0, -877.5, 266.0}
    ],
    [
      {-200.0, -877.57, 269.5},
      {-203.9, -880.11, 272.9},
      {-212.0, -880.62, 281.0},
      {-222.0, -880.62, 293.0}
    ],
    [
      {-232.0, -880.62, 306.0},
      {-237.0, -880.23, 318.0},
      {-238.5, -878.23, 324.0},
      {-236.0, -878.24, 334.0},
      @drusera_place
    ]
  ]

  @legs length(@road)

  # Whom she makes, in order, and where they stand on the plateau (ours).
  @villagers %{
    frizlets:
      {53_263, [{-231.3, -878.29, 330.9}, {-236.1, -878.27, 331.0}, {-238.4, -878.29, 326.8}]},
    steamgliders:
      {53_264, [{-259.6, -878.29, 339.0}, {-257.1, -878.26, 343.1}, {-259.6, -878.29, 347.3}]},
    dawngrazers:
      {53_762, [{-238.4, -878.29, 359.5}, {-236.1, -878.26, 355.3}, {-231.3, -878.29, 355.4}]}
  }

  # The shrubs and boulders of the instance document, each with the way its guardian takes up onto the plateau.
  @spots [
    {{-206.3, 374.0},
     [
       {-212.4, -880.62, 368.9},
       {-217.0, -880.4, 365.0},
       {-223.9, -880.34, 359.2},
       {-228.5, -878.23, 355.4}
     ]},
    {{-238.9, 295.3},
     [
       {-239.6, -880.62, 303.3},
       {-240.1, -880.22, 309.3},
       {-240.9, -880.22, 318.2},
       {-241.4, -878.24, 324.2}
     ]},
    {{-282.1, 320.6},
     [
       {-277.7, -880.62, 323.1},
       {-272.5, -879.97, 326.1},
       {-264.7, -880.04, 330.6},
       {-259.5, -878.22, 333.6}
     ]},
    {{-284.0, 371.8},
     [
       {-275.9, -880.62, 366.1},
       {-270.9, -880.0, 362.7},
       {-263.6, -880.06, 357.5},
       {-258.7, -878.23, 354.0}
     ]},
    {{-197.2, 367.6},
     [
       {-207.8, -880.62, 361.9},
       {-213.1, -880.45, 359.1},
       {-221.0, -880.39, 354.9},
       {-226.3, -878.23, 352.1}
     ]},
    {{-251.8, 293.9},
     [
       {-250.0, -880.62, 303.8},
       {-249.0, -880.18, 309.7},
       {-247.4, -880.2, 318.5},
       {-246.4, -878.24, 324.4}
     ]},
    {{-204.9, 319.3},
     [
       {-209.2, -880.62, 322.0},
       {-214.3, -880.44, 325.1},
       {-221.9, -880.38, 329.9},
       {-227.0, -878.24, 333.1}
     ]},
    {{-291.0, 360.6},
     [
       {-280.7, -880.62, 356.8},
       {-275.0, -879.94, 354.8},
       {-266.6, -880.01, 351.7},
       {-260.9, -878.23, 349.6}
     ]}
  ]
  # Where the four guardians then stand, in the order they were made.
  @guardian_places [
    {-249.9, -878.28, 328.6},
    {-254.4, -878.28, 331.8},
    {-254.4, -878.29, 354.5},
    {-249.9, -878.29, 357.7}
  ]
  # A shrub becomes a Leaf Guardian, a boulder a Stone Guardian: their objectives and how many each takes.
  @guardians %{@shrub => {53_260, @shrubs}, @boulder => {53_265, @boulders}}
  @of_each 2

  # The three building sites. `focus`: the focal point (42314, 42312, 42313). `pillars`: the map's props that rise,
  # from the middle of the back to the ends. `yaw`: the props'. `families`: who moves in, and where (43884 to 43889).
  @sites %{
    south: %{
      focus: {-240.04, -880.24, 375.27},
      back: {-241.5, -879.77, 419.0},
      yaw: 0.518,
      pillars: [
        [{4_683_686, {-245.27, -1013.65, 423.57}}, {4_683_687, {-238.04, -1013.65, 423.6}}],
        [{4_683_685, {-252.44, -1013.65, 423.25}}, {4_683_688, {-231.07, -1013.65, 423.68}}],
        [{4_683_701, {-255.63, -1013.65, 416.73}}, {4_683_689, {-227.59, -1013.65, 417.02}}]
      ],
      families:
        {53_762, [{{-246.48, -879.82, 407.46}, -0.719}, {{-237.56, -879.82, 407.24}, 0.689}]}
    },
    northeast: %{
      focus: {-214.32, -880.44, 326.3},
      back: {-176.0, -879.77, 306.0},
      yaw: 2.611,
      pillars: [
        [{4_685_599, {-174.05, -1012.95, 299.26}}, {4_685_597, {-170.46, -1012.95, 305.53}}],
        [{4_685_598, {-177.47, -1012.95, 293.18}}, {4_685_600, {-167.15, -1012.95, 311.91}}],
        [{4_685_595, {-184.97, -1012.95, 293.5}}, {4_685_596, {-171.2, -1012.95, 317.93}}]
      ],
      families:
        {53_763, [{{-194.08, -879.82, 310.28}, 2.651}, {{-187.95, -879.82, 314.06}, 1.253}]}
    },
    northwest: %{
      focus: {-269.57, -879.99, 327.06},
      back: {-309.0, -879.77, 304.0},
      yaw: -1.576,
      pillars: [
        [{4_685_607, {-312.24, -1013.73, 298.75}}, {4_685_609, {-315.88, -1013.73, 304.99}}],
        [{4_685_610, {-308.37, -1013.73, 292.69}}, {4_685_608, {-319.43, -1013.73, 310.99}}],
        [{4_685_606, {-301.13, -1013.74, 293.19}}, {4_685_605, {-315.4, -1013.73, 317.33}}]
      ],
      families:
        {53_264, [{{-298.2, -879.82, 306.69}, 3.283}, {{-301.71, -879.82, 313.4}, -1.464}]}
    }
  }
  # The floor of a building, where a pillar comes through it.
  @floor -879.77

  # -- what is ours or read off a recording to a second or two, in one place ------------------------------

  @walk_speed 7.0
  @waits_m 22.0
  @arrived_m 14.0

  # Drusera's display, in ms from its start: her lines, her casts (2 s each) and the Elder.
  @witness_lines [
    {506_148, 0},
    {518_895, 6_000},
    {508_705, 27_000},
    {508_706, 33_000},
    {508_720, 41_000}
  ]
  @witness_makes [frizlets: 11_000, steamgliders: 16_000, dawngrazers: 21_000, elder: 29_000]
  @her_cast_ms 2_000
  @elder_greets_ms 36_000
  @witness_ms 45_000

  # A guardian stands 4 s after the cast and walks off 3.5 s later.
  @guardian_ms 4_000
  @guardian_leaves_ms 3_500
  @guardian_speed 4.0

  @ring_cast_ms 4_000
  @circle_message_ms 7_000
  @learn_building_ms 10_000

  # The work on a building: what happens how long after the cast. It counts as whole at 10.5 s of its 11.
  @stages [{1_000, :dust}, {3_500, 0}, {6_000, 1}, {8_000, 2}]
  @built_ms 10_500
  # Nobody looked after it for this long (the check comes every 500 ms): the instance stood empty, and what had risen
  # sinks back.
  @broken_ms 3_000
  @ring_m 48.0
  @warn_ms 5_000
  @families_ms 5_000

  # -- lines (LocalizedText) and communicator messages ------------------------------------------------------

  # "Are you ready to learn more ...? Follow me.", "After the Eldan were gone ...", "It's very special to me ..."
  @follow_me 506_079
  @lonely 519_128
  @special 506_080
  # The Elder: "Greetings, Lady Drusera ...", "Now that we are many, shelter ...", "Sadly, we have nothing ..."
  @greetings 508_708
  @shelter 511_309
  @hungry 511_012
  # "It's hard to create living beings from nothing, so try ... stones and shrubs."
  @stones_and_shrubs 519_065
  # "I think that can be managed. ... meet me by the Carmine Garden."
  @managed 511_013
  # Messages: with the guardians done, "stay in my circle", "you left it", the shelters done.
  @guardians_done [{6693, 1_000}, {6694, 11_000}]
  @stay_in_the_circle 6730
  @left_the_circle 6729
  @splendid 6695

  def drusera, do: @drusera
  def elder, do: @elder
  def elder_place, do: {@elder_place, @elder_yaw}
  def centre, do: @centre
  def drusera_place, do: {@drusera_place, @drusera_yaw}
  def life_gift, do: @life_gift
  def life, do: @life
  def building_gift, do: @building_gift
  def building, do: @building
  def sites, do: @sites
  def road, do: [[@road_start] | @road]
  def spots, do: for({{x, z}, _way} <- @spots, do: {x, z})

  @doc """
  The state of a run's start.

  `drusera`: where she is (nil: still on her side of the chasm). `leg`, `walks_until`: the leg of the road she walks
  next and when she is done with the last (nil: she has not set off). `made`: what her casts have made. `guardians`:
  how many of each were begun. `sites`: the buildings under way. `built`: those that stand. `ring`: `:shown`, `:hidden` (while a player builds) or nil.
  `warned`: when a player was last told to stay in the circle.
  """
  def new,
    do: %{
      drusera: nil,
      leg: 0,
      walks_until: nil,
      made: MapSet.new(),
      guardians: %{},
      sites: %{},
      built: MapSet.new(),
      ring: nil,
      warned: %{}
    }

  @doc "The building pillars, all down: the floors stand bare until a player builds. Nothing harms shrubs and boulders."
  def load do
    still = %{invulnerable: true, passive: true, stationary: true}

    for(id <- [@shrub, @boulder], do: {:set_flags, {:creature_id, id}, still}) ++ pillars()
  end

  defp pillars do
    for(
      {site, %{yaw: yaw, pillars: rows}} <- @sites,
      {row, n} <- Enum.with_index(rows),
      {prop, at} <- row
    ) do
      {:spawn, @building_pillar, at,
       door: true,
       tag: {:pillars, site, n},
       active_prop_id: prop,
       yaw: yaw,
       keep_height: true,
       far_view: true}
    end ++
      for({site, _} <- @sites, n <- 0..2, do: {:door, {:spawned, {:pillars, site, n}}, :open})
  end

  @doc "Is Create Sentient Life lent?"
  def creating?(state), do: open?(state, @shrubs) or open?(state, @boulders)

  @doc "Is Grow Building lent?"
  def building?(state), do: open?(state, @build)

  @doc "Has the group reached the village?"
  def reached?(state), do: done?(state, @follow)

  @doc "Where a player who fell is then put back: the square, looking at its middle, with the way they face."
  def back, do: {{-243.0, -878.24, 350.0}, 0.0}

  # -- the steps -----------------------------------------------------------------------------------------------

  @doc "A step of the event opened, counted or closed: `{actions, state}`."
  def step(@follow, :active, 0, state) do
    {drusera_at(@road_start, @road_start_yaw, @drusera) ++ [line(@follow_me, 1_500)],
     village(state, %{drusera: :road})}
  end

  def step(@witness, :active, 0, state) do
    {here, state} = in_the_square(state)

    lines = for {text, ms} <- @witness_lines, do: line(text, ms)
    makes = for {what, ms} <- @witness_makes, do: {:timer, {:village, {:makes, what}}, ms}

    {here ++
       lines ++
       makes ++
       [elder_line(@greetings, @elder_greets_ms), {:timer, {:advance, @witness}, @witness_ms}],
     state}
  end

  def step(@learn, :succeeded, _count, state), do: {[line(@stones_and_shrubs, 1_000)], state}

  # (An Elder who is not there yet, the display cut short, comes now, to be asked.)
  def step(@ask, :active, 0, state) do
    {elder, state} = make(:elder, state)
    {elder ++ for({id, ms} <- @guardians_done, do: message(id, ms)), state}
  end

  def step(@learn_building, :active, 0, state) do
    {[
       elder_line(@shelter, 0),
       {:timer, {:village, :casts_ring}, @ring_cast_ms},
       message(@stay_in_the_circle, @circle_message_ms),
       {:timer, {:advance, @learn_building}, @learn_building_ms}
     ], state}
  end

  def step(@build, :active, 0, state), do: ring(state)

  def step(@build, :succeeded, _count, state),
    do:
      {[
         {:despawn, {:spawned, :ring}}
         | for({site, _} <- @sites, do: {:despawn, {:spawned, {:focus, site}}})
       ], village(state, %{ring: nil})}

  def step(@ask_again, :active, 0, state), do: {[message(@splendid, 1_000)], state}

  def step(@ask_again, :succeeded, _count, state),
    do: {[elder_line(@hungry, 0), line(@managed, 5_000)], state}

  def step(_id, _status, _count, state), do: {[], state}

  # Her place in the square: she walks the last of the road there, or stands there at once.
  defp in_the_square(%{village: %{leg: leg}} = state) when leg == @legs,
    do: {[], village(state, %{drusera: :square})}

  defp in_the_square(state),
    do: stand(village(state, %{leg: @legs}), :square, @drusera_place, @drusera_yaw, @drusera)

  @doc "Drusera, as Creature2 `creature`, stands at a place called `where`, unless she does already."
  def stand(%{village: %{drusera: where}} = state, where, _position, _yaw, _creature),
    do: {[], state}

  def stand(state, where, position, yaw, creature),
    do: {drusera_at(position, yaw, creature), village(state, %{drusera: where})}

  defp elder_line(text_id, ms), do: {:timer, {:elder_line, text_id}, ms}

  # -- twice a second --------------------------------------------------------------------------------------------

  @doc "She leads on, who reaches the plateau has followed her, and the buildings under way rise or sink."
  def check(players, state, ctx) do
    {lead, state} = lead(players, state, Context.now(ctx))
    {work, state} = work(players, state, Context.now(ctx))
    {ring, state} = ring_back(state)
    {lead ++ work ++ ring, state}
  end

  defp lead(players, state, now) do
    if open?(state, @follow) do
      %{leg: leg, walks_until: until} = state.village

      cond do
        Enum.any?(players, &(Context.distance(&1.position, @centre) <= @arrived_m)) ->
          {[advance(@follow)], state}

        leg < @legs and (until == nil or now >= until) and
            Enum.any?(players, &with_her?(&1.position, stop(leg))) ->
          walk(state, leg, now)

        true ->
          {[], state}
      end
    else
      {[], state}
    end
  end

  # Near her, or already past her.
  defp with_her?(position, her),
    do:
      Context.distance(position, her) <= @waits_m or
        Context.distance(position, @centre) < Context.distance(her, @centre)

  # Where she stands before leg `n`.
  defp stop(0), do: @road_start
  defp stop(n), do: @road |> Enum.at(n - 1) |> List.last()

  defp walk(state, leg, now) do
    points = Enum.at(@road, leg)
    ms = walk_ms([stop(leg) | points], @walk_speed)

    talk =
      case leg do
        0 -> [line(@lonely, 1_000)]
        1 -> [line(@special, 2_000)]
        _ -> []
      end

    looks = if leg == @legs - 1, do: [{:timer, {:village, :arrived}, ms + 200}], else: []

    {[{:move_path, {:spawned, :drusera}, points, @walk_speed} | talk ++ looks],
     village(state, %{leg: leg + 1, walks_until: now + ms})}
  end

  defp walk_ms(points, speed) do
    points
    |> Enum.zip(tl(points))
    |> Enum.map(fn {a, b} -> Context.distance(a, b) end)
    |> Enum.sum()
    |> then(&round(&1 / speed * 1000))
  end

  # -- her casts and what stands after them -----------------------------------------------------------------------

  @doc false
  def timer(:arrived, _data, _ctx, state) do
    if state.village.drusera in [:road, :square],
      do: {[{:face, {:spawned, :drusera}, @centre}], state},
      else: {[], state}
  end

  def timer({:makes, what}, _data, _ctx, state) do
    if MapSet.member?(state.village.made, what) or state.village.drusera != :square,
      do: make(what, state),
      else:
        {cast_at(place(what), @her_cast_ms) ++ [{:timer, {:village, {:made, what}}, @her_cast_ms}],
         state}
  end

  def timer({:made, what}, _data, _ctx, state), do: make(what, state)

  def timer({:guardian, guid}, number, ctx, state) do
    case Context.creature(ctx, guid) do
      %{creature_id: id, position: at, rotation: {yaw, _, _}} when is_map_key(@guardians, id) ->
        {guardian, objective} = @guardians[id]
        who = {:spawned, {:guardian, number}}

        {[
           {:despawn, guid},
           {:spawn, guardian, at, yaw: yaw, level: 40, tag: {:guardian, number}},
           {:set_flags, who, %{invulnerable: true, passive: true}},
           {:timer, {:village, {:guardian_leaves, number}}, @guardian_leaves_ms, at},
           advance(objective)
         ], state}

      _ ->
        {[], state}
    end
  end

  def timer({:guardian_leaves, number}, {x, _, z}, _ctx, state) do
    {_, way} = Enum.min_by(@spots, fn {{sx, sz}, _} -> (sx - x) ** 2 + (sz - z) ** 2 end)
    to = Enum.at(@guardian_places, number, List.last(@guardian_places))
    {[{:move_path, {:spawned, {:guardian, number}}, way ++ [to], @guardian_speed}], state}
  end

  def timer(:casts_ring, _data, _ctx, state) do
    # (the step is over already: the next one has put the circle there)
    if open?(state, @learn_building),
      do: {cast_at(@centre, @her_cast_ms) ++ [{:timer, {:village, :ring}, @her_cast_ms}], state},
      else: {[], state}
  end

  def timer(:ring, _data, _ctx, state) do
    if open?(state, @learn_building) or open?(state, @build), do: ring(state), else: {[], state}
  end

  def timer({:families, site}, _data, _ctx, state) do
    {creature, places} = @sites[site].families
    {for({at, yaw} <- places, do: villager(creature, at, yaw)) ++ [peaceful()], state}
  end

  def timer(_name, _data, _ctx, state), do: {[], state}

  defp place(:elder), do: @elder_place
  defp place(what), do: @villagers[what] |> elem(1) |> Enum.at(1)

  # What a cast of hers makes, once.
  defp make(what, state) do
    if MapSet.member?(state.village.made, what),
      do: {[], state},
      else: {made(what), village(state, %{made: MapSet.put(state.village.made, what)})}
  end

  defp made(:elder),
    do: [
      {:spawn, @elder, @elder_place, yaw: @elder_yaw, level: 40, tag: :elder},
      {:set_flags, {:spawned, :elder}, %{invulnerable: true, passive: true}}
    ]

  defp made(what) do
    {creature, places} = @villagers[what]

    for({x, _, z} = at <- places, do: villager(creature, at, facing({x, z}, @centre))) ++
      [peaceful()]
  end

  defp villager(creature, at, yaw),
    do: {:spawn, creature, at, yaw: yaw, level: 40, tag: :villagers}

  defp peaceful, do: {:set_flags, {:spawned, :villagers}, %{invulnerable: true, passive: true}}

  # (forward is (-sin yaw, -cos yaw))
  defp facing({x, z}, {tx, _, tz}), do: :math.atan2(x - tx, z - tz)

  # -- the player's powers ------------------------------------------------------------------------------------------

  @doc """
  Create Sentient Life took these units: the first shrub or boulder of a kind still wanted becomes a guardian. Each
  kind gives two, however many more stand about.
  """
  def create(%{targets: targets}, state, ctx) do
    found =
      Enum.find_value(targets, fn guid ->
        with false <- MapSet.member?(state.grown, guid),
             %{creature_id: id} when is_map_key(@guardians, id) <- Context.creature(ctx, guid),
             {_, objective} = @guardians[id],
             true <-
               open?(state, objective) and Map.get(state.village.guardians, id, 0) < @of_each do
          {guid, id}
        else
          _ -> nil
        end
      end)

    case found do
      nil ->
        :ok

      {guid, id} ->
        begun = state.village.guardians
        number = begun |> Map.values() |> Enum.sum()
        state = village(state, %{guardians: Map.update(begun, id, 1, &(&1 + 1))})

        {[{:timer, {:village, {:guardian, guid}}, @guardian_ms, number}],
         %{state | grown: MapSet.put(state.grown, guid)}}
    end
  end

  @doc """
  Grow Building was cast at a focal point: its building is begun, and rises from then on (`check/3`). One player builds
  at a site, and at one site at a time.
  """
  def build(%{player: guid, targets: targets}, state, ctx) do
    now = Context.now(ctx)

    with true <- building?(state),
         site when site != nil <- site_of(targets, ctx),
         false <- MapSet.member?(state.village.built, site),
         %{} = player <- Context.player(ctx, guid) do
      taken? = Enum.any?(state.village.sites, fn {s, work} -> s == site or work.by == guid end)

      cond do
        not in_ring?(player.position) -> outside(guid, state, now)
        taken? -> :ok
        true -> begin(site, guid, state, now)
      end
    else
      _ -> :ok
    end
  end

  defp site_of(targets, ctx) do
    Enum.find_value(targets, fn guid ->
      case Context.creature(ctx, guid) do
        %{creature_id: @focal_point, position: at} ->
          @sites |> Enum.min_by(fn {_, s} -> Context.distance(s.focus, at) end) |> elem(0)

        _ ->
          nil
      end
    end)
  end

  defp begin(site, guid, state, now) do
    work = %{by: guid, began: now, last: now, stage: 0}
    {hide, state} = ring_away(state)
    {hide, sites(state, Map.put(state.village.sites, site, work))}
  end

  defp go_on(site, work, state, now) do
    done = now - work.began
    reached = Enum.count(@stages, fn {ms, _} -> ms <= done end)

    rises =
      @stages
      |> Enum.slice(work.stage, max(reached - work.stage, 0))
      |> Enum.flat_map(fn {_, what} -> rise(site, what) end)

    if done >= @built_ms do
      state = village(state, %{built: MapSet.put(state.village.built, site)})

      {rises ++
         [
           {:despawn, {:spawned, {:focus, site}}},
           {:despawn, {:spawned, {:dust, site}}},
           {:timer, {:village, {:families, site}}, @families_ms},
           advance(@build)
         ], sites(state, Map.delete(state.village.sites, site))}
    else
      {rises,
       sites(state, Map.put(state.village.sites, site, %{work | last: now, stage: reached}))}
    end
  end

  defp rise(site, :dust), do: [dust(site, @sites[site].back)]

  defp rise(site, n) do
    feet =
      for {_prop, {x, _, z}} <- Enum.at(@sites[site].pillars, n), do: dust(site, {x, @floor, z})

    feet ++ [{:door, {:spawned, {:pillars, site, n}}, :close}]
  end

  # (it raises its dust as it comes: Creature2ActionSet 3009, on birth)
  defp dust(site, at), do: {:spawn, @dust, at, tag: {:dust, site}, keep_height: true}

  # Each building under way goes on while its player stands in the circle. It sinks back when they are dead or gone, or
  # leave the circle, which they are told.
  defp work(players, state, now) do
    Enum.reduce(state.village.sites, {[], state}, fn {site, work}, {actions, state} ->
      builder = Enum.find(players, &(&1.guid == work.by))

      {more, state} =
        cond do
          builder == nil or now - work.last > @broken_ms ->
            sink(site, state)

          not in_ring?(builder.position) ->
            {sinks, state} = sink(site, state)
            {told, state} = outside(work.by, state, now)
            {sinks ++ told, state}

          true ->
            go_on(site, work, state, now)
        end

      {actions ++ more, state}
    end)
  end

  defp sink(site, state) do
    sinks = for n <- 0..2, do: {:door, {:spawned, {:pillars, site, n}}, :open}

    {sinks ++ [{:despawn, {:spawned, {:dust, site}}}],
     sites(state, Map.delete(state.village.sites, site))}
  end

  defp outside(guid, state, now) do
    case state.village.warned[guid] do
      at when is_integer(at) and now - at < @warn_ms ->
        {[], state}

      _ ->
        {[{:talking_head, guid, @left_the_circle}],
         village(state, %{warned: Map.put(state.village.warned, guid, now)})}
    end
  end

  @doc "Is `position` in Drusera's circle?"
  def in_ring?(position), do: Context.distance(position, @centre) <= @ring_m

  # -- the circle and the focal points ----------------------------------------------------------------------------------

  # The circle and a focal point over each site, once.
  defp ring(%{village: %{ring: nil}} = state) do
    focal_points =
      for {site, %{focus: at}} <- @sites,
          do: {:spawn, @focal_point, at, tag: {:focus, site}, keep_height: true}

    {[circle() | focal_points], village(state, %{ring: :shown})}
  end

  defp ring(state), do: {[], state}

  defp circle, do: {:spawn, @ring, @centre, tag: :ring, keep_height: true}

  defp ring_away(%{village: %{ring: :shown}} = state),
    do: {[{:despawn, {:spawned, :ring}}], village(state, %{ring: :hidden})}

  defp ring_away(state), do: {[], state}

  defp ring_back(%{village: %{ring: :hidden, sites: sites}} = state) when sites == %{} do
    # (with the last building the step is over at once, and the circle with it)
    if building?(state) and MapSet.size(state.village.built) < map_size(@sites),
      do: {[circle()], village(state, %{ring: :shown})},
      else: {[], state}
  end

  defp ring_back(state), do: {[], state}

  # -- the state ------------------------------------------------------------------------------------------------------------

  defp village(state, changes), do: %{state | village: Map.merge(state.village, changes)}
  defp sites(state, sites), do: village(state, %{sites: sites})
end
