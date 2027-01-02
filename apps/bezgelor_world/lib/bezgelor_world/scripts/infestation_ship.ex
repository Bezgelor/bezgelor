defmodule BezgelorWorld.Scripts.InfestationShip do
  @moduledoc """
  What happens aboard the X-82 cargo ship of Infestation (world 1232) as the group walks through it, as a community tester
  saw it on retail (places measured in the client):

    * the hinged vent of the Cargo Dock (area prop 1070940) swings open when a player passes it and a Lashing Horror comes
      out (Creature2 22663 "Open Vent", the same model, bound to the prop);
    * a patrol of two Scuttling Shredders and a Lashing Horror walks between the dock and the Cargo Bay;
    * going down into the Cargo Bay (within 4 m of the line between -98.95 -503.42 171.13 and -96.27 -502.04 106.24) Captain Tolben warns of hull breaches; five seconds later the bay
      goes into lockdown (the lights go down) and the hull breaches begin (1007 "Seal Hull Breaches", with the optional 1006 "Rescue the
      Shiphands"): one after the other on the bay's sides, each with a shiphand about 20 m away whom the breach pulls slowly
      through the air towards it. Sealing the breach drops the shiphand to the floor; a shiphand who reaches it is lost to
      space, and with them the rescue;
    * the door to the Medical Bay opens at its panel (Creature2 22662, as on Outpost M-13; a second one inside) and shuts again behind the
      group (-34.19 -522.65 82.23); it opens again with the medical supplies on normal, after the attack on the medbay
      on veteran (guess);
    * the veteran objectives: tagging the cargo (4699) from the start, the attack on the medbay (4698) after the
      supplies (a community tester: only on veteran);
    * a tagged Cargo Container says in a story panel that it is ready for pickup, or that it was infested: then a Lashing
      Terror and a Lashing Horror come out of it (three retail recordings);
    * the medical supplies give "Administering Medicine" (Spell4 29487, 2 s, 3 m: the button beside 231 "Heal Contaminated
      Shiphands" on the tracker, retail screenshot); the contaminated shiphands wear "Contamination" (29516, the yellow
      haze, which the spell asks of its target: prerequisite 7406), and each one healed loses it and counts once
      (`Scripts.InfestationMedicine` reports the cast); out of each healed shiphand come a Lashing Horror and two
      Scuttling Shredders;
    * after the medical supplies Tolben's "we have meds", a quake, the six Lumbering Parasites of 229 along the way back
      (four of them walking back and forth), the lights going down with Tolben's warning of something in the walls, and
      Ensign Bardlet, hiding in the Medical Bay, is killed by a parasite;
    * the vents of the Blue Sparrow: beside each a group of Lashing Horrors and Scuttling Shredders mixed at random, and
      the contamination meter (the client's hazard 51) that fills by an open vent and poisons at 100.

  The breach places are the nine of the archived Jabbithole sightings (reference); six of them are drawn for a run (retail
  showed six of several possible places). The next breach comes 5.5 s after the last was dealt with (retail, timed); how fast it pulls and the 1.5 m that counts as reached
  are guesses.
  """
  use BezgelorWorld.Script, map: 1232

  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList, ServerStoryPanelCustomShow}
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Script.Context

  @event 95
  @tick_ms 1_000
  @door 22_494
  @panel 22_662
  @breach 36_844
  # the hazard Hull Breach (Creature2 31631, "w1606 - Hull Breach - Hazard"): the same model, shown sealed
  @sealed_breach 31_631
  # Its StandStates, tried in the client by a community tester: 4 the open breach pulling, 5 nothing drawn, 1-3 and 6-8
  # the honeycomb force field (1 as on retail, the tester).
  @sealed_state 1
  @vent 22_493
  # The Cargo Container of 4699 (veteran), and what tagging one says (LocalizedText 655891 "Cargo successfully tagged for
  # pickup.", 655892 "The cargo was infested by a creature!"). One in two is infested: 8 of the 17 that can be read in three
  # retail recordings, others in each run.
  @cargo 69_877
  @cargo_tagged 655_891
  @cargo_infested 655_892
  @infested_in 2
  @tolben 71_764
  @contaminated 23_837
  @contamination 29_516
  @heal 231
  @find_medbay 1438
  # A healed shiphand bursts into flesh 1.4 s after the heal and the parasites stand 0.3 s later (a community tester on
  # retail, timed in a video: heal 12:52.633, the shiphand takes ~125k damage and dies 12:54.000, the adds 12:54.333).
  # The killing blow is Administering Medicine's own Damage row (1.5 s after its cast, `Spell.Caster`
  # @friendly_damage_spells), which the client shows as the body bursting; the script kills a shiphand that hit missed
  # when the adds stand (no burst then).
  @adds_after_ms 1_700
  # The Cargo Dock's vent closes again a minute after a horror came out, and opens for the next one passing by.
  @dock_vent_reset_ms 60_000
  # After the medical supplies (a community tester on retail, timed in a video from the pick-up at 10:14.367): Tolben's
  # "we have meds" at once, a quake at +6.0 s, the parasites at +7.4 s, the lights going down from +8.7 s for six seconds
  # with Tolben's second line at the darkest point (+11.7 s).
  @parasites_after_ms 7_400
  @quake_after_ms 6_000
  @dark_after_ms 8_700
  @dark_ms 6_000
  @bulkheads_after_ms 11_700
  # (Spell4 33672 "Generic Camera Shake (25m)"; the dark: FullScreenEffect 19, the black vignette, designed: the ship's own
  # lights going out are no spell the tables name)
  @quake 33_672
  @dark 19
  # Ensign Bardlet, hiding in the Medical Bay: his line when a player comes near, and his last when the parasites come.
  @bardlet 22_686
  @bardlet_near 10.0
  @bardlet_kill 42_383
  # The vents' contamination: the client's hazard 51 "Contamination" (Hazard.tbl: meter 100, rate 2.5, at 100 Spell4 42376
  # "Bio Contamination"), stepped every 0.5 s within 12 m of an open vent; it rises 2.5 a step and falls 10 (a community
  # tester on retail: 5, 8, 10, 13 at 0.43-0.55 s by a vent, then -10 each 0.5 s once it was closed). The 12 m are a guess.
  @gas_hazard 51
  @gas_ms 500
  @gas_range 12.0
  # (the rise is the table's 2.5 a step, the fall four times that)
  @gas_fall 4
  # The parasites notice no one on another deck (the walkway over the bay: a community tester pulled one through the floor).
  @deck_height 4.0

  # The Lumbering Parasites after the supplies (measured in the client, yaw in degrees): a patrol between two points, or
  # standing.
  @parasites [
    {:patrol, {-65.16, -497.23, 113.12, 6.80}, {-68.52, -497.20, 165.34}},
    {:stand, {-106.51, -507.24, 116.61, 113.89}},
    {:patrol, {-84.36, -512.91, 139.16, 89.27}, {-52.34, -514.16, 138.63}},
    {:stand, {-34.29, -522.66, 74.92, 1.76}},
    {:patrol, {0.35, -497.18, 113.74, 177.45}, {-0.64, -499.99, 88.87}},
    {:patrol, {-7.62, -500.00, 84.35, 89.15}, {9.47, -500.01, 83.53}}
  ]

  # The Cargo Bay's (the first three) run over its floors, not through the walkway: from the dock and the walkway round the
  # opening to two flights of stairs, down those to the landing in the west, and by the ramp to the bay's floor under the
  # walkway. The heights and edges are the client's own floors (tools/terrain/extract_floors.py), each stretch walked past
  # its walls, rails and props with tools/traversal/world_trace.py: a prop lies across the north flight but for its south
  # edge, and a crate stands at the landing's edge south of the ramp. The cargo patrol walks and runs over them too.
  # The Medical Bay's, the dock's and the Blue Sparrow's parasites and the vents' groups have the same floors, and keep the
  # usual 40 m: the stairs between the dock and the Blue Sparrow, and the slope in the Medical Bay, are nearer than that.
  @bay_parasites [0, 1, 2]
  @bay_floors [
    # the way through the Blue Sparrow's cockpit door, its round deck, the stairs up from it and their gate (4 m wide)
    {{-1.5, 1.5}, {-16.0, 23.0}, -499.88},
    {{-22.0, 24.0}, {23.0, 92.8}, -500.05},
    {{-2.0, 2.0}, {92.8, 98.0}, {:z, -500.05, -497.25}},
    {{-2.0, 2.0}, {98.0, 103.5}, -497.25},
    # the dock and the way from there, its gate (6 m wide), the walkway, the heads of the north and the south flight
    {{-5.0, 10.0}, {103.5, 146.0}, -497.25},
    {{-53.0, -5.0}, {136.0, 144.0}, -497.25},
    {{-42.0, -22.0}, {127.0, 136.0}, -497.25},
    {{-57.0, -53.0}, {136.0, 142.0}, -497.25},
    {{-72.0, -57.0}, {107.0, 171.0}, -497.25},
    {{-87.0, -72.0}, {108.0, 117.5}, -497.25},
    {{-87.0, -72.0}, {160.0, 169.0}, -497.25},
    # the north flight, past the prop, and the south flight; the floor at their feet
    {{-100.0, -87.0}, {112.0, 118.5}, {:x, -503.75, -497.25}},
    {{-113.0, -100.0}, {118.0, 118.8}, {:x, -510.25, -503.75}},
    {{-113.0, -87.0}, {160.0, 169.0}, {:x, -510.25, -497.25}},
    {{-115.5, -113.0}, {118.0, 118.8}, -510.25},
    {{-115.5, -113.0}, {160.0, 169.0}, -510.25},
    # the landing, the head of the ramp, the ramp, the bay
    {{-135.0, -115.5}, {100.0, 178.0}, -510.25},
    {{-115.5, -112.0}, {127.0, 146.0}, -510.12},
    {{-112.0, -102.0}, {127.0, 146.0}, {:x, -510.12, -512.88}},
    {{-102.0, -76.0}, {124.0, 156.0}, -512.88},
    # through the bay's door (6 m wide) into the hall and the corridor behind it, down that to the Medical Bay's door
    # (as wide) and in: the dock lies over the corridor, so without these a player there would count as on the dock
    {{-76.0, -70.0}, {136.0, 142.0}, -512.88},
    {{-70.0, -62.0}, {133.5, 145.0}, -512.88},
    {{-62.0, -57.0}, {137.0, 143.0}, {:x, -512.88, -514.15}},
    {{-57.0, -46.0}, {137.0, 143.0}, -514.15},
    {{-46.0, -37.0}, {137.0, 143.0}, {:x, -514.15, -515.45}},
    {{-37.0, -27.0}, {118.0, 143.0}, -515.45},
    {{-43.0, -27.0}, {92.0, 118.0}, {:z, -522.6, -515.45}},
    {{-43.0, -27.0}, {90.0, 92.0}, -522.6},
    {{-37.0, -31.0}, {84.0, 90.0}, -522.65},
    # the Medical Bay's upper half, the slope down across its corner (it runs diagonally: a strip of it), the lower half
    {{-38.5, -10.0}, {40.0, 84.0}, -522.65},
    {{-50.0, -38.5}, {54.0, 84.0}, -522.65},
    {{-51.0, -38.5}, {42.5, 45.5}, {:x, -525.6, -522.65}},
    {{-54.0, -51.0}, {8.0, 45.5}, -525.6},
    {{-74.0, -54.0}, {8.0, 80.0}, -525.6},
    {{-51.0, -26.0}, {8.0, 34.0}, -525.6}
  ]
  # The landing is up to 55 m from the walkway's ends, past the 40 m at which a creature gives up (designed).
  @bay_leash 60.0
  @bay %{floor_plan: @bay_floors, leash: @bay_leash}
  # The two groups that stand on the landing (the instance document's spawns, by their middles) run over them too. They
  # keep the usual 40 m: the longest class spell reaches 40 m, and the way to a player that near ends within 38 m.
  @landing_groups [{-126.50, 137.88}, {-132.34, 106.77}]
  @landing_group_range 4.0

  @medbay_door {-34.13, -522.84, 86.57}
  @behind_medbay_door {-34.19, -522.65, 82.23}

  # (the yaw in radians: the area prop's 42.69 degrees)
  @dock_vent %{at: {-8.22, -496.30, 131.73}, prop: 1_070_940, place: {-9.07, -497.34, 131.90}, yaw: 0.7451}
  # Tolben's warning: a player crossing the line down into the Cargo Bay, between two points measured on retail by a
  # community tester (the stairs and the floor below; jumping down from the walkway crosses it too), within 4 m of it
  # on the ground plan, any height.
  @breach_line {{-98.95, -503.42, 171.13}, {-96.27, -502.04, 106.24}}
  @breach_line_range 4.0
  @patrol [{-70.80, -497.24, 166.03}, {-124.21, -510.20, 164.04}]

  # The archived Jabbithole sightings of the Hull Breach (zone 21, world 1232), each placed in the client by a community
  # tester (all nine shown at once): moved 0.4 m south (the second), 1 m south and 1.5 m up (the fourth), 1 m south and
  # 2 m up (the sixth), 0.2 m south (the ninth); the others as recorded.
  @breach_places [
    {-166.0, -493.0, 139.0},
    {-132.0, -504.0, 90.4},
    {-141.0, -510.0, 119.0},
    {-98.42, -499.71, 171.43},
    {-132.0, -504.0, 186.0},
    {-84.19, -509.68, 160.10},
    {-122.92, -510.25, 107.52},
    {-153.0, -503.0, 104.0},
    {-84.0, -488.0, 103.2}
  ]
  @breaches 6
  # Breaches that do not face the middle of the bay, upright (a community tester in the client, all nine shown at once).
  # The breach's broken face is on its back: at yaw 0 (a unit's forward is north) the face looks south, at pi north.
  # The ninth faces north (tipped back), the fourth and the sixth south; the third and the seventh lie on the floor, their
  # face down into it (tipped a quarter up: tipped down, the back was on top).
  @breach_facing %{
    {-141.0, -510.0, 119.0} => %{yaw: 0.0, pitch: :math.pi() / 2},
    {-98.42, -499.71, 171.43} => %{yaw: 0.0},
    {-84.19, -509.68, 160.10} => %{yaw: 0.0},
    {-122.92, -510.25, 107.52} => %{yaw: 0.0, pitch: :math.pi() / 2},
    # (tipped and turned out of the wall: placed in the client by a community tester with /c place)
    {-84.0, -488.0, 103.2} => %{yaw: :math.pi(), pitch: -40 * :math.pi() / 180, roll: 30 * :math.pi() / 180}
  }
  @bay_centre {-124.5, -510.2, 132.2}
  @bay_floor -510.2
  @victim_distance 20.0
  # (Explosive Decompression, Spell4 39978, the breach's pull: a forced move of 20 s, so 20 m in 20 s)
  @pull_speed 1.0
  @decompression 39_978
  @reached 1.5
  # The next breach fails 5.5 s after the last was sealed (or its shiphand lost) (a community tester on retail: sealed
  # 07:09.767, the next 07:15.267).
  @breach_after_ms 5_500

  # The lines (LocalizedText): Tolben's warning, the lockdown, a failed force field, the shiphand's cry.
  @warning 378_413
  @lockdown 378_281
  @cry 347_444
  @toxic_gas 192_061
  @meds 192_064
  @bulkheads 192_063
  @bardlet_hello 192_742
  @bardlet_last 347_437
  # LocalizedText 378467, shown in the client's urgent warning panel (like Icebox Mk. 2's alert), not by Tolben
  # ("One of the force fields has failed! Quick, seal the breach before it's too late!")
  @field_failed_text 378_467

  # The groups that come in beside the three vents (measured in the client by a community tester): three each, Lashing
  # Horrors and Scuttling Shredders mixed at random, never more than two shredders (retail:
  # https://youtu.be/TlsLQkC2tno?t=177). Three a group is a guess.
  @vent_groups [{-5.17, -498.87, 30.57}, {10.58, -498.92, 67.77}, {-11.09, -498.92, 78.27}]
  @vent_group_size 3

  # Where the Lashing Horror out of an infested container stands: about 4 m to the side of it, on the same deck. Which side
  # is seen on retail at the first three containers (in the Cargo Dock's pile of crates, on the walkway, beside the red
  # crate); at the other three it is a guess. The floors are measured in the client, but for the first, which is inside the
  # pile: there it is the container's height.
  @cargo_horrors [
    {13.4, -497.0, 133.7},
    {-84.5, -497.05, 104.0},
    {-9.5, -497.24, 109.0},
    {-89.0, -494.19, 138.0},
    {-124.0, -498.87, 179.0},
    {-25.5, -515.53, 128.5}
  ]

  @doc "The places a hull breach can appear (Jabbithole)."
  def breach_places, do: @breach_places

  @doc "Where the shiphand of a breach at `place` stands: about 20 m from it towards the middle of the Cargo Bay, on the floor."
  def victim_place({bx, _by, bz}) do
    {cx, _, cz} = @bay_centre
    {dx, dz} = {cx - bx, cz - bz}
    len = max(:math.sqrt(dx * dx + dz * dz), 0.001)
    {bx + dx / len * @victim_distance, @bay_floor, bz + dz / len * @victim_distance}
  end

  @doc """
  A breach faces across the Cargo Bay, towards the wall opposite (a community tester in the client: at a fixed yaw they
  stood edge-on in the wall and floor): the yaw (radians, as the server's) from its place to the middle of the bay.
  """
  def breach_yaw(place) do
    case @breach_facing[place] do
      %{yaw: yaw} -> yaw
      nil -> BezgelorCore.Telegraph.angle_to(place, @bay_centre)
    end
  end

  @doc "How far a breach at `place` tips up (radians)."
  def breach_pitch(place), do: get_in(@breach_facing, [place, :pitch]) || 0.0

  @doc "How far a breach at `place` is turned about the way it looks (radians)."
  def breach_roll(place), do: get_in(@breach_facing, [place, :roll]) || 0.0

  @impl true
  def on_load(ctx) do
    {landing_groups(ctx) ++ patrol(ctx) ++ veteran_cargo(ctx) ++ [{:timer, :tick, @tick_ms}],
     %{breaches: Enum.take_random(@breach_places, @breaches), opened: 0, victims: %{}, flags: MapSet.new(), meters: %{}, closed: MapSet.new()}}
  end

  # Tagging the cargo (4699) is the veteran mission's (a community tester on retail).
  defp veteran_cargo(ctx), do: if(veteran?(ctx), do: [{:public_event, :activate, @event, 4699}], else: [])

  @impl true
  # The breaches sealed: "Find the Medical Bay" is back on the tracker.
  def on_public_event_objective(@event, 1007, :succeeded, _count, _ctx),
    do: [{:public_event, :activate, @event, @find_medbay}]

  # The vents open: the groups beside them, and the contamination meter starts. Once: each closed vent reports 228 as
  # :active again with its new count.
  def on_public_event_objective(@event, 228, :active, _count, ctx) do
    s = current(ctx)

    if MapSet.member?(s.flags, :vent_groups),
      do: :ok,
      else: {vent_groups(ctx) ++ [{:timer, :gas, @gas_ms}], s |> mark(:venting) |> mark(:vent_groups)}
  end

  # The vents closed: Tolben sends the group on to find medical supplies.
  def on_public_event_objective(@event, 228, :succeeded, _count, ctx) do
    s = current(ctx)
    {[{:talking_head, :players, {:text, @toxic_gas, @tolben}}], s |> mark(:airlock) |> unmark(:venting)}
  end

  # After the medical supplies: on veteran the attack on the medbay (4698, whose target group holds only the veteran
  # fiend), after which the door opens again; on normal there is no attack, and the door opens again at once (guess).
  def on_public_event_objective(@event, 230, :succeeded, _count, ctx) do
    parasites = [
      {:talking_head, :players, {:text, @meds, @tolben}},
      {:timer, :quake, @quake_after_ms},
      {:timer, :parasites, @parasites_after_ms},
      {:timer, :dark, @dark_after_ms, %{ms: @dark_ms}},
      {:timer, :bulkheads, @bulkheads_after_ms}
    ]

    if veteran?(ctx),
      do: {parasites ++ [{:public_event, :activate, @event, 4698}], current(ctx)},
      else: {parasites ++ door(ctx, :open), current(ctx)}
  end

  def on_public_event_objective(@event, 4698, :succeeded, _count, ctx), do: {door(ctx, :open), current(ctx)}

  # 231 opens with the supplies: the shiphands (phase 3, spawned with it) take on their contamination once they are in.
  # Administering Medicine on the tracker is the definition's (`abilities`), which gives it to whoever joins later too.
  def on_public_event_objective(@event, @heal, :active, _count, _ctx),
    do: [{:timer, :contaminate, 500}]

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # Administering Medicine reached a unit (Scripts.InfestationMedicine): a contaminated shiphand not yet healed loses its
  # contamination and counts for 231.
  @impl true
  def on_signal(:medicine, %{unit: unit}, ctx) do
    s = current(ctx)
    healed = Map.get(s, :healed, MapSet.new())

    case Context.creature(ctx, unit) do
      %{creature_id: @contaminated, position: at} ->
        if Enum.any?(healed, &(Context.distance(&1, at) < 1.0)) do
          :ok
        else
          burst = %{at: at}

          {[
             {:remove_aura, unit, @contamination, :any},
             {:set_flags, unit, %{no_loot: true}},
             {:public_event, :advance, @event, @heal, 1},
             {:timer, {:burst, unit}, @adds_after_ms, burst}
           ], Map.put(s, :healed, MapSet.put(healed, at))}
        end

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # A healed shiphand: a Lashing Horror and two Scuttling Shredders burst out of them (a community tester on retail). They
  # run over the ship's floors, and follow as far as the bay's parasites: a shiphand stands on the walkway, and the way
  # from there to a player who jumped down into the bay leads 48 m off.
  defp out_of_shiphand(ctx, {x, y, z}) do
    opts = Map.merge(@bay, %{level: level(ctx), faction: 218, aggro: true})

    for {cid, dx} <- [{creature(ctx, 36_506, 69_021), 0.0}, {creature(ctx, 36_505, 69_020), 1.5},
                      {creature(ctx, 36_505, 69_020), -1.5}],
        do: {:spawn, cid, {x + dx, y, z}, opts}
  end

  @impl true
  def on_activate(_player, %{creature_id: @panel}, _kind, ctx) do
    s = current(ctx)
    {door(ctx, :open), %{s | flags: MapSet.put(s.flags, :medbay_open)}}
  end

  def on_activate(_player, %{creature_id: @breach, guid: guid}, _kind, ctx), do: sealed(ctx, guid)

  # A vent closed shuts for everyone (StandState 3; it was created open).
  def on_activate(_player, %{creature_id: @vent, guid: guid}, _kind, ctx) do
    s = current(ctx)
    {[{:stand_state, guid, 3}], Map.put(s, :closed, MapSet.put(Map.get(s, :closed, MapSet.new()), guid))}
  end

  # A container tagged (the end of the two seconds of its cast). The client stops drawing it (prerequisite 36921, its bit of
  # 4699), but the unit stays on the server: once each.
  def on_activate(_player, %{creature_id: @cargo, guid: guid}, _kind, ctx) do
    s = current(ctx)
    tagged = Map.get(s, :tagged, %{})

    with true <- veteran?(ctx) and not is_map_key(tagged, guid),
         %{position: at} <- Context.creature(ctx, guid) do
      infested = infested?()
      {cargo_actions(at, infested), Map.put(s, :tagged, Map.put(tagged, guid, infested))}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc "Whether a tagged container is infested. `random` is `fn n -> 1..n end` (`:rand.uniform/1`)."
  @spec infested?((pos_integer() -> pos_integer())) :: boolean()
  def infested?(random \\ &:rand.uniform/1), do: random.(@infested_in) == 1

  @doc "What tagging the container at `at` does (veteran only): its line and, out of an infested one, its two parasites."
  def cargo_actions(_at, false), do: [cargo_line(@cargo_tagged)]

  def cargo_actions(at, true) do
    opts = %{level: 50, faction: 218, aggro: true}
    beside = Enum.min_by(@cargo_horrors, &Context.distance(&1, at))
    [cargo_line(@cargo_infested), {:spawn, 69_023, at, opts}, {:spawn, 69_021, beside, opts}]
  end

  # (to everyone in the mission, as its other warnings: a guess, the recordings show one player's screen)
  defp cargo_line(text), do: {:packet, :players, ServerStoryPanelCustomShow.new(:default, text)}

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = current(ctx)
    {a1, s} = dock_vent(ctx, s)
    {a2, s} = tolben(ctx, s)
    {a3, s} = medbay_door(ctx, s)
    {a4, s} = pull(ctx, s)
    {a5, s} = walk(s)
    {a6, s} = bardlet(ctx, s)
    {a1 ++ a2 ++ a3 ++ a4 ++ a5 ++ a6 ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer(:lockdown, _data, ctx) do
    s = current(ctx)

    {[
       {:talking_head, :players, {:text, @lockdown, @tolben}},
       # (1006, the rescue, is on the tracker from the start: the definition's bonus)
       {:public_event, :activate, @event, 1007},
       # (off the tracker while the breaches hold the group: a community tester on retail)
       {:public_event, :deactivate, @event, @find_medbay}
     ] ++ darkness(@dark_ms) ++ next_breach_timer(0), s}
  end

  # The next breach: the first with the lockdown, each other 5.5 s after the one before was dealt with.
  def on_timer(:breach, _data, ctx) do
    s = current(ctx)

    if s.opened < @breaches do
      open_breach(ctx, s)
    else
      :ok
    end
  end

  # The lights go down (and come back `ms` later).
  def on_timer(:dark, %{ms: ms}, _ctx), do: darkness(ms)
  def on_timer(:light, _data, _ctx), do: [{:screen_effect_end, :players, @dark}]
  def on_timer(:quake, _data, _ctx), do: [{:visual, :players, @quake}]
  def on_timer(:bulkheads, _data, _ctx), do: [{:talking_head, :players, {:text, @bulkheads, @tolben}}]

  def on_timer(:gas, _data, ctx) do
    s = current(ctx)
    {actions, s} = gas(ctx, s)
    more = MapSet.member?(s.flags, :venting) or map_size(Map.get(s, :meters, %{})) > 0
    {actions ++ if(more, do: [{:timer, :gas, @gas_ms}], else: []), s}
  end

  # Ensign Bardlet's last words, and the parasite by him kills him.
  def on_timer(:bardlet_dies, _data, _ctx) do
    [{:cast, {:spawned, :parasite_3}, @bardlet_kill, {:creature_id, @bardlet}}, {:kill, {:creature_id, @bardlet}}]
  end

  def on_timer(:parasites, _data, ctx) do
    spawns =
      for {parasite, i} <- Enum.with_index(@parasites) do
        {x, y, z, yaw} = elem(parasite, 1)

        way = if i in @bay_parasites, do: @bay, else: %{floor_plan: @bay_floors}

        {:spawn, creature(ctx, 22_669, 69_018), {x, y, z},
         Map.merge(way, %{tag: :"parasite_#{i}", level: level(ctx), faction: 218, yaw: yaw * :math.pi() / 180, aggro_height: @deck_height})}
      end

    spawns ++ [{:timer, :parasites_walk, 500}, {:say, {:creature_id, @bardlet}, {:line, @bardlet_last}}, {:timer, :bardlet_dies, 1_500}]
  end

  # (they set off once they stand in the world)
  def on_timer(:parasites_walk, _data, _ctx) do
    for {{:patrol, {x, y, z, _}, to}, i} <- Enum.with_index(@parasites),
        do: {:patrol, {:spawned, :"parasite_#{i}"}, [{x, y, z}, to], %{speed: 2.0, mode: :back_and_forth}}
  end

  # 1.7 s after the heal the parasites stand where the shiphand burst (and a shiphand still alive dies).
  def on_timer({:burst, unit}, %{at: at}, ctx), do: [{:kill, unit} | out_of_shiphand(ctx, at)]

  def on_timer(:dock_vent_reset, _data, ctx) do
    s = current(ctx)
    {[{:stand_state, {:spawned, :dock_vent}, 3}], %{s | flags: MapSet.delete(s.flags, :dock_vent)}}
  end

  # Contaminated, and lootless from now on: the medicine's killing blow (29487's own Damage row, 1.5 s after the cast) lands
  # before its spell script tells this script (1.7 s), so the flag set on :medicine alone came too late and the shiphand dropped credits (Zone.Loot).
  def on_timer(:contaminate, _data, _ctx),
    do: [{:apply_aura, {:creature_id, @contaminated}, @contamination}, {:set_flags, {:creature_id, @contaminated}, %{no_loot: true}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # -- the dock vent, the warning, the medbay door ----------------------------------------------------------------------

  defp dock_vent(ctx, s) do
    if once?(s, :airlock, :dock_vent) and near?(ctx, @dock_vent.at, 7.0) do
      vent =
        if MapSet.member?(s.flags, :dock_vent_spawned),
          do: {:stand_state, {:spawned, :dock_vent}, 4},
          else:
            {:spawn, 22_663, @dock_vent.place,
             %{tag: :dock_vent, yaw: @dock_vent.yaw, active_prop_id: @dock_vent.prop, stand_state: 4, faction: 219, level: 1}}

      {[
         vent,
         {:spawn, creature(ctx, 36_506, 69_021), @dock_vent.place,
          %{
            tag: :dock_vent_horror,
            level: level(ctx),
            faction: 218,
            aggro: true,
            floor_plan: @bay_floors
          }},
         {:timer, :dock_vent_reset, @dock_vent_reset_ms}
       ], s |> mark(:dock_vent) |> mark(:dock_vent_spawned)}
    else
      {[], s}
    end
  end

  defp tolben(ctx, s) do
    if once?(s, :airlock, :warned) and on_line?(ctx, @breach_line, @breach_line_range) do
      {[{:talking_head, :players, {:text, @warning, @tolben}}, {:timer, :lockdown, 5_000}], mark(s, :warned)}
    else
      {[], s}
    end
  end

  defp medbay_door(ctx, s) do
    if once?(s, :medbay_open, :medbay_shut) and near?(ctx, @behind_medbay_door, 2.0),
      do: {door(ctx, :close), mark(s, :medbay_shut)},
      else: {[], s}
  end

  defp door(ctx, how) do
    for d <- Context.creatures(ctx, @door), Context.distance(d.position, @medbay_door) <= 1.0, do: {:door, d.guid, how}
  end

  # (told by their places: the groups beside the vents are the same creatures, off this plan)
  defp landing_groups(ctx) do
    for cid <- [creature(ctx, 36_505, 69_020), creature(ctx, 36_506, 69_021)],
        at <- @landing_groups,
        guid <- Context.placed_at(ctx, cid, at, @landing_group_range),
        do: {:set_floor_plan, guid, @bay_floors}
  end

  defp patrol(ctx) do
    [a, b] = @patrol

    for {cid, i} <-
          Enum.with_index([creature(ctx, 36_505, 69_020), creature(ctx, 36_505, 69_020), creature(ctx, 36_506, 69_021)]) do
      dz = (i - 1) * 1.5
      tag = :"cargo_patrol_#{i}"
      route = [shift(a, dz), shift(b, dz)]

      {:spawn, cid, hd(route), Map.merge(@bay, %{tag: tag, level: level(ctx), faction: 218, yaw: :math.pi() / 2})}
    end
  end

  # (the patrol sets off on the first tick, once it stands in the world)
  defp walk(s) do
    if MapSet.member?(s.flags, :walking) do
      {[], s}
    else
      [a, b] = @patrol

      walks =
        for i <- 0..2 do
          dz = (i - 1) * 1.5

          {:patrol, {:spawned, :"cargo_patrol_#{i}"}, [shift(a, dz), shift(b, dz)],
           %{speed: 2.5, mode: :back_and_forth}}
        end

      {walks, mark(s, :walking)}
    end
  end

  defp shift({x, y, z}, dz), do: {x, y, z + dz}

  # -- the hull breaches -----------------------------------------------------------------------------------------------

  defp next_breach_timer(ms), do: [{:timer, :breach, max(ms, 1)}]

  defp open_breach(ctx, s) do
    k = s.opened
    place = Enum.at(s.breaches, k)
    victim_at = victim_place(place)
    breach_tag = :"hull_breach_#{k}"
    victim_tag = :"breach_victim_#{k}"
    {bx, by, bz} = place

    # (the first comes with Tolben's lockdown; each after it with the client's warning)
    warning = if k == 0, do: [], else: [{:packet, :players, ServerStoryPanelCustomShow.new(:urgent, @field_failed_text)}]

    actions = warning ++ [
      # (its entry of 1007's checklist: the client draws it open while that bit is clear, prerequisite 14337)
      {:spawn, @breach, place, %{tag: breach_tag, quest_checklist_idx: k, faction: 219, level: 13, keep_height: true, yaw: breach_yaw(place), pitch: breach_pitch(place), roll: breach_roll(place), stand_state: 4}},
      {:spawn, creature(ctx, 36_852, 69_089), victim_at, %{tag: victim_tag, faction: 843, level: level(ctx) - 1}}
    ]

    # (it cries out and starts to drift on the next tick, once it stands in the world)
    victims = Map.put(s.victims, k, %{tag: victim_tag, breach_tag: breach_tag, at: {bx, by, bz}, state: :new})
    {actions, %{s | opened: k + 1, victims: victims}}
  end

  # A shiphand that reaches its breach is sucked out: gone, and the rescue (1006) fails.
  defp pull(ctx, s) do
    Enum.reduce(s.victims, {[], s}, fn
      {k, %{state: :new, tag: tag, at: at, breach_tag: breach_tag} = v}, {acc, s} ->
        # (the breach casts Explosive Decompression at it: the wind and the pull's visuals)
        {acc ++
           [
             {:say, {:spawned, tag}, {:line, @cry}},
             {:cast, {:spawned, breach_tag}, @decompression, {:spawned, tag}},
             {:move_to, {:spawned, tag}, at, @pull_speed}
           ],
         %{s | victims: Map.put(s.victims, k, %{v | state: :pulled})}}

      {k, %{state: :pulled, tag: tag, at: at} = v}, {acc, s} ->
        case Context.spawned(ctx, tag) |> Enum.map(&Context.creature(ctx, &1)) |> Enum.filter(&match?(%{alive?: true}, &1)) do
          [%{position: p} | _] ->
            if Context.distance(p, at) <= @reached do
              {acc ++ [{:despawn, {:spawned, tag}}] ++ rescue_failed(s) ++ next_breach_timer(@breach_after_ms),
               %{s | victims: Map.put(s.victims, k, %{v | state: :lost}), flags: MapSet.put(s.flags, :lost)}}
            else
              {acc, s}
            end

          # Explosive Decompression's own DespawnUnit (20 s after its cast, Spell4Effects 88494) took it out first, or it
          # died: lost as well.
          [] ->
            {acc ++ rescue_failed(s) ++ next_breach_timer(@breach_after_ms),
             %{s | victims: Map.put(s.victims, k, %{v | state: :lost}), flags: MapSet.put(s.flags, :lost)}}
        end

      _, acc ->
        acc
    end)
  end

  defp rescue_failed(s), do: if(MapSet.member?(s.flags, :lost), do: [], else: [{:public_event, :fail, @event, 1006}])

  # Sealing a breach drops its shiphand to the floor, where it stands; all six sealed with nobody lost is the rescue.
  defp sealed(ctx, guid) do
    s = current(ctx)

    case Enum.find(s.victims, fn {_k, v} -> guid in Context.spawned(ctx, v.breach_tag) end) do
      {k, %{state: state, tag: tag} = v} when state in [:new, :pulled] ->
        # (a fresh shiphand where it hung: Explosive Decompression's DespawnUnit, 20 s after the cast, would still take
        # the one it was cast at)
        drop =
          for g <- Context.spawned(ctx, tag), %{position: {x, y, z}} <- [Context.creature(ctx, g)] do
            [
              {:despawn, g},
              {:spawn, creature(ctx, 36_852, 69_089), {x, y, z}, %{tag: tag, faction: 843, level: level(ctx) - 1}},
              {:move_to, {:spawned, tag}, {x, @bay_floor, z}, 8.0}
            ]
          end
          |> List.flatten()

        # (sealed: the wind stops and the blue honeycomb field covers the hole, StandState @sealed_state; retail video
        # seen by a community tester: the field shows after sealing). The objective's breach cannot show it: the client
        # draws 36844 only while its own bit of 1007 is clear (prerequisiteIdAnimState 14337), so the sealed one went
        # from view (the server still had it, a client test). In its place the hazard Hull Breach of the same model
        # (31631, no such gate), drawn at 36844's size (modelScale 0.8 against 1.0) and not to be used.
        place = Enum.at(s.breaches, k)
        sealed_tag = :"sealed_breach_#{k}"

        field = [
          {:despawn, {:spawned, v.breach_tag}},
          {:spawn, @sealed_breach, place,
           %{tag: sealed_tag, faction: 219, level: 13, keep_height: true, yaw: breach_yaw(place), pitch: breach_pitch(place),
             roll: breach_roll(place), stand_state: @sealed_state, scale: 0.8}},
          {:set_flags, {:spawned, sealed_tag}, %{passive: true, stationary: true, invulnerable: true, untargetable: true}}
        ]

        drop = field ++ drop

        s = %{s | victims: Map.put(s.victims, k, %{v | state: :saved})}
        saved = Enum.count(s.victims, fn {_, v} -> v.state == :saved end)

        rescued =
          if saved == @breaches and not MapSet.member?(s.flags, :lost),
            do: [{:public_event, :succeed, @event, 1006}],
            else: []

        {drop ++ rescued ++ next_breach_timer(@breach_after_ms), s}

      _ ->
        :ok
    end
  end

  # -- helpers -----------------------------------------------------------------------------------------------------------

  defp current(ctx),
    do: Context.state(ctx) || %{breaches: @breach_places, opened: 0, victims: %{}, flags: MapSet.new(), meters: %{}, closed: MapSet.new()}

  defp mark(s, name), do: %{s | flags: MapSet.put(s.flags, name)}
  defp unmark(s, name), do: %{s | flags: MapSet.delete(s.flags, name)}

  defp darkness(ms), do: [{:screen_effect, :players, @dark}, {:timer, :light, ms}]

  # -- the vents' groups and contamination --------------------------------------------------------------------------------

  defp vent_groups(ctx) do
    for at <- @vent_groups, {cid, p} <- Enum.zip(vent_group(ctx), ring(at, 2.0, @vent_group_size)) do
      {:spawn, cid, p, %{level: level(ctx), faction: 218, floor_plan: @bay_floors}}
    end
  end

  @doc "A vent's group: `@vent_group_size` Lashing Horrors and Scuttling Shredders at random, at most two shredders."
  def vent_group_kinds do
    shredders = Enum.random(0..min(2, @vent_group_size))
    Enum.shuffle(List.duplicate(:shredder, shredders) ++ List.duplicate(:horror, @vent_group_size - shredders))
  end

  defp vent_group(ctx) do
    for kind <- vent_group_kinds(),
        do: if(kind == :shredder, do: creature(ctx, 36_505, 69_020), else: creature(ctx, 36_506, 69_021))
  end

  # Contamination at 100: three of the vents' kind come at the player (guess: a community tester's impression of retail;
  # no table names it: 42376, the poison at 100, only deals damage).
  defp overflow_group(ctx, at) do
    for {cid, p} <- Enum.zip(vent_group(ctx), ring(at, 3.0, @vent_group_size)),
        do:
          {:spawn, cid, p,
           %{level: level(ctx), faction: 218, aggro: true, floor_plan: @bay_floors}}
  end

  defp ring({x, y, z}, r, n) do
    for i <- 0..(n - 1) do
      a = 2 * :math.pi() * i / n
      {x + r * :math.sin(a), y, z + r * :math.cos(a)}
    end
  end

  # Hazard.tbl row 51, for a server whose extracted client data has no Hazard.json (the store loads it from there).
  @gas_row %{
    id: 51,
    hazardTypeEnum: 1,
    meterChangeRate: 2.5,
    meterMaxValue: 100,
    meterThreshold00: 100.0,
    meterThreshold01: 0.0,
    meterThreshold02: 0.0,
    spell4IdThresholdProc00: 42_376,
    spell4IdThresholdProc01: 0,
    spell4IdThresholdProc02: 0
  }

  @doc "The contamination hazard's row: the store's (Hazard.json), else the same row of Hazard.tbl kept here."
  def gas_entry, do: Hazard.entry(@gas_hazard) || @gas_row

  @doc """
  One step (0.5 s) of a player's contamination meter (nil while they have none) by whether they stand by an open vent:
  the meter and what to do (`BezgelorWorld.Hazard.step/4`: up the table's 2.5, down four times that).
  """
  def gas_step(entry, meter, exposed?),
    do: Hazard.step(entry, meter, exposed?, if(exposed?, do: 1, else: @gas_fall))

  defp gas(ctx, s) do
    entry = gas_entry()
    open = open_vents(ctx, s)
    players = Map.new(Context.players(ctx), &{&1.guid, &1})
    meters = Map.take(Map.get(s, :meters, %{}), Map.keys(players))

    {meters, actions} =
      Enum.reduce(players, {meters, []}, fn {guid, p}, {meters, acc} ->
        exposed? = p.alive? and Enum.any?(open, &(Context.distance(&1, p.position) <= @gas_range))
        {meter, out} = gas_step(entry, Map.get(meters, guid), exposed?)
        meters = if meter, do: Map.put(meters, guid, meter), else: Map.delete(meters, guid)
        {meters, acc ++ hazard_actions(entry, meter, out, guid)}
      end)

    # A player whose meter first reaches the top: a group of three at them (once a run each).
    overflowed = Map.get(s, :overflowed, MapSet.new())

    full =
      for {guid, %{value: v}} <- meters, v >= entry.meterMaxValue, guid not in overflowed, do: players[guid]

    adds = Enum.flat_map(full, &overflow_group(ctx, &1.position))
    overflowed = Enum.reduce(full, overflowed, &MapSet.put(&2, &1.guid))
    {actions ++ adds, s |> Map.put(:meters, meters) |> Map.put(:overflowed, overflowed)}
  end

  defp open_vents(ctx, s) do
    if MapSet.member?(s.flags, :venting) do
      closed = Map.get(s, :closed, MapSet.new())
      for v <- Context.creatures(ctx, @vent), v.guid not in closed, do: v.position
    else
      []
    end
  end

  # (as the Everstar Grove's pools: the list goes before each action, the client fails an action for a hazard it has no
  # entry for)
  defp hazard_actions(entry, meter, actions, guid) do
    Enum.flat_map(actions, fn
      :enable -> [{:packet, guid, hazard_list(entry, meter)}, hazard_action(guid, ServerHazardAction.enable())]
      :update -> [{:packet, guid, hazard_list(entry, meter)}, hazard_action(guid, ServerHazardAction.updated())]
      :remove -> [{:packet, guid, %ServerHazardList{hazards: []}}, hazard_action(guid, ServerHazardAction.remove())]
      {:start_spell, spell} -> [{:apply_aura, guid, spell}]
      {:end_spell, spell} -> [{:remove_aura, guid, spell}]
      _ -> []
    end)
  end

  defp hazard_action(guid, action),
    do: {:packet, guid, %ServerHazardAction{hazard_id: @gas_hazard, action: action}}

  defp hazard_list(entry, meter) do
    %ServerHazardList{
      hazards: [
        ServerHazardList.hazard(
          hazard_id: @gas_hazard,
          type: entry.hazardTypeEnum,
          meter: meter.value,
          max: entry.meterMaxValue,
          current_threshold: meter.tier,
          proc_spell4_id: Hazard.spell(entry, meter.tier) || 0
        )
      ]
    }
  end

  # -- Ensign Bardlet -----------------------------------------------------------------------------------------------------

  defp bardlet(ctx, s) do
    if MapSet.member?(s.flags, :bardlet) do
      {[], s}
    else
      near =
        for b <- Context.creatures(ctx, @bardlet), near?(ctx, b.position, @bardlet_near), do: b

      if near != [],
        do: {[{:talking_head, :players, {:text, @bardlet_hello, @bardlet}}], mark(s, :bardlet)},
        else: {[], s}
    end
  end

  # (`ready` is set and `done` is not)
  defp once?(s, ready, done), do: MapSet.member?(s.flags, ready) and not MapSet.member?(s.flags, done)

  defp near?(ctx, at, range),
    do: Enum.any?(Context.players(ctx), &(&1.alive? and Context.distance(&1.position, at) <= range))

  # A living player within `range` of the segment a-b on the ground plan (x, z), at any height.
  defp on_line?(ctx, {a, b}, range),
    do: Enum.any?(Context.players(ctx), &(&1.alive? and line_distance(&1.position, a, b) <= range))

  @doc false
  def line_distance({px, _, pz}, {ax, _, az}, {bx, _, bz}) do
    {dx, dz} = {bx - ax, bz - az}
    len2 = dx * dx + dz * dz
    t = if len2 == 0, do: 0.0, else: max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / len2))
    :math.sqrt(:math.pow(px - (ax + t * dx), 2) + :math.pow(pz - (az + t * dz), 2))
  end

  defp veteran?(ctx), do: match?(%{difficulty: 1}, Context.instance(ctx))
  defp creature(ctx, normal, veteran), do: if(veteran?(ctx), do: veteran, else: normal)
  defp level(ctx), do: if(veteran?(ctx), do: 50, else: 20)
end
