defmodule BezgelorWorld.Housing.PlugChallengeFlowTest do
  @moduledoc """
  A plug's challenge through the real residence zone instance (GitHub #1020): the Prospector Plot
  on plot 6 stands its Detonator and Mine Spots on the plot; Gold Grab is unlocked when the owner
  walks onto the plot, not before; the Detonator starts it and wakes the Mine Spots. The Moonshiner
  Cabin on plot 1 stands its vat and stations; jumps in the vat start and count This Ain't No
  Bathtub Hooch!, and its stations count in the brew's order. The Whirlwind on plot 2 launches a
  player up its funnel, and its crystals start and count Rider on the Storm. The Weather Control
  Station on plot 3 boosts the players on it; its container starts Grounding the Storm and
  discharges it, the sixth strike in a row fails it, and surviving completes it. The Cubig Feeder
  on plot 4 starts When Cubigs Fly and brings its Bigpig, which bounces a player; its Cubigs count.
  The Ice Pond on plot 1 makes its ice slippery; its scanner starts Ice Anomalies, and an anomaly
  run into counts and moves on. The Eldan Excavation on plot 1 starts Cracking the Code at its
  Research Desk, and its units count in the code's order. The Lopp Party on plot 1 starts Shiny
  Vind Chase at its incense, and a vind run into counts while the incense's spell is on the player.
  The Bone Pit on plot 5 starts That's the Spirit! at its Spirit Zapper; a spirit selected is
  zapped, dragged to a trapper and counts, and the trapper is dark for the next; a player with the
  zapper's aura holds its gun. The Medical Station on plot 2 lays a patient on each of its beds; a
  patient's minigame passed starts and counts Medic!, a failed one counts nothing, and a bed whose
  patient was treated or perished takes a new one. The Flying Saucer on plot 3 keeps its pen's
  abductions going; a player under a beam starts Intercept the Ikthians, and an animal whose beam is
  broken enough times in the air is released and counts. The Garbage Dump on plot 1 stands its
  piles on the mound; a player at one starts Dump Diving, and a dive whose minigame passes throws
  the player out by a treasure, whose kill counts its size; a failed one brings a Stinky monster.
  The Protostar Hazard Training Course on plot 1 throws a player up onto its platform from its grav
  lift; its console counts down and starts Evasive Maneuvers for the players on the platform, its
  hazards' hits count (a turning cross's in its burning phase, the gas's for who stands in it), the
  7th fails it and the player is taken down, and a run that lasts to the end completes. The Spooky
  Graveyard on plot 1 starts Heart and Souls at its crypt; a gravestone wakes a spirit and lays out
  patches of dirt, digs bring up its item (or a Lost Soul to fight), and its thanks count, the digs
  themselves nothing. The Anti-Air Defense Tower on plot 2 takes a player up from its pad; a Rocket
  Launcher starts Steamglider Flurry, the gliders come, and one shot down counts, the ability's casts
  nothing. The Webbed Wood on plot 1 keeps Anachronondax for a player on the plot, at their level; a
  Spider Egg broken starts and counts Eggbeater, her Venomous Mandible breaks the eggs before her,
  and her death fails the run. Shardspire Canyon on plot 1 lightens the players on it; its Plushie
  starts Top of the World and its Vind Plushie at the summit completes it. The Magma Flow on plot 1
  burns ten fires; one stepped on goes out, starts and counts Stomping Grounds, and is lit again, and
  Primal Blazes come from the second on. The Strain Maw on plot 2 starts Give 'Em the Boot at its box,
  with a bar whose button is the kick; a corrupted jabbit kicked into the maw counts, one kicked
  elsewhere does not, and the run fails once every Slippery Jabbit is dead. The Osun Foundry on plot 1
  starts Tower Defender at its book, with a bar of four powers; the Osun walk up whatever hits them, the
  waves count by the clock, the fourth Osun at the top fails the run, and one that holds completes. The
  Protostar Snowfield on plot 2 starts Making It Snow at its Translocator; piles vacuumed up are snow to
  blow at the ball, and a full ball detonated counts. The Blasted Landscape on plot 1 shows its player their
  own faction's beacon, which starts Blasted Landscape Onslaught!; a wave counts when all of it is dead. The
  Trench Battlefield on plot 1 starts at its Start Control; the invaders walk by the turrets into the trench,
  a turret shoots and is knocked out, an explosive is disarmed or blows, and the fifth through fails the run.
  The Boxing Gym on plot 1 starts Super Brawl! at P.A.P.P.I.; twelve rounds of opponents come for a player in the
  ring, whose ropes throw back who touches them. The Shade's Pyre on plot 2 starts Climbing the Pyre on its first
  big ledge and completes it at the top. Ice-Shaper's Lair on plot 1 gets new snow while a player is there; the first
  one got starts Ice-Shaper's Prize and counts, and its cyclones throw a player up. The Zombie Playground on plot 1
  starts Squirg Run at the Shady Skull; a station's element kills the zombies weak to it, a hazard takes it away, and
  the last zombie down completes the run.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Housing.{Commands, PlugChallenges}
  alias BezgelorWorld.{Instances}
  alias BezgelorWorld.Instances.Manager

  alias BezgelorWorld.Scripts.Housing.{
    Anachronondax,
    BathtubHooch,
    BlastedLandscape,
    BoxingRopes,
    ClimbingThePyre,
    CrackingTheCode,
    DumpDiving,
    EvasiveManeuvers,
    GoldGrab,
    GroundingTheStorm,
    HealthPowerup,
    IceAnomalies,
    IceShapersPrize,
    InterceptTheIkthians,
    Medic,
    Patient,
    RiderOnTheStorm,
    ShinyVindChase,
    Eggbeater,
    GiveEmTheBoot,
    HeartAndSouls,
    MakingItSnow,
    SquirgRun,
    SteamgliderFlurry,
    StompingGrounds,
    SuperBrawl,
    ThatsTheSpirit,
    TopOfTheWorld,
    TowerDefender,
    TrenchBattlefield,
    TrenchInvader,
    WhenCubigsFly
  }

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Test.SpellPacketDecode

  alias BezgelorWorld.Zone.{
    CreatureCombat,
    HousingPlugs,
    Instance,
    InstanceSupervisor,
    OutfitAuras,
    PlayerChallenges
  }

  @open 625
  @gold_grab 963
  @hooch 649
  @rider 631
  @storm 743
  @funnel 37_662
  @crystal 37_718
  @container 42_307
  @strike_unit 42_365
  @detonator 45_594
  @mine_spot 45_802
  @nugget 45_591
  @vat 49_012
  @spigot 39_144
  @cubigs 990
  @anomalies 747
  @feeder 45_419
  @spawnpoint 47_863
  @bigpig 45_439
  @flying_cubig 47_901
  @golden_cubig 50_295
  @safe_fall 41_888
  @scanner 42_370
  @anomaly 42_327
  @code 632
  @machine 37_741
  @desk 41_266
  @vind_chase 740
  @incense 42_280
  @vind 42_278
  @spirits 636
  @zapper 37_881
  @spirit 37_810
  @medic 1073
  @ikthians 745
  @dump 739
  @evasive 974
  @console 47_070
  @lift 46_991
  @center_caster 47_041
  @side_caster 47_073
  @souls 742
  @flurry 989
  @eggbeater 681
  @top 753
  @stomping 988
  @boot 1096
  @defender 971
  @snow 1119
  @onslaught 987
  @trench 746
  @brawl 1132
  @pyre 1116
  @prize 1135
  @squirg 1136

  # The challenge indexes are built at start-up (`BezgelorWorld.Warmup`); left lazy, the zone's first
  # challenge tick builds them and stalls for a second or two. The quest tag givers are read at the first
  # unit activation.
  setup_all do
    :ok = BezgelorWorld.Challenge.warm()
    _ = BezgelorWorld.Quest.TagAuras.givers()
    # As the server does when it starts: left to the zone's first ground cast, it held the zone for seconds.
    _ = BezgelorWorld.Faction.warm()
    :ok
  end

  setup do
    {:ok, account} =
      Accounts.create_account(
        "plugch#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "PlugRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, owner} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Owner#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 20,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if old == nil,
        do: Application.delete_env(:bezgelor_world, :housing_build_ms),
        else: Application.put_env(:bezgelor_world, :housing_build_ms, old)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, state: state}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  defp at_home(state, owner) do
    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    state = enter_world(state)
    {_packets, state} = Commands.run(["home"], state)
    state = enter_world(state)
    key = state.session_data.zone_key
    {state, key}
  end

  defp zone_state(key),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))

  defp units(key, creature_id) do
    for %{entity: %{creature_id: ^creature_id}} = c <-
          BezgelorWorld.Zone.Creatures.list(zone_state(key).zone_creatures),
        do: c
  end

  defp player(key), do: zone_state(key).player_info |> Map.keys() |> List.first()
  defp challenges(key, guid), do: Instance.activity(key, {:player_challenges, guid})

  defp unlocked?(key, guid, id),
    do: match?(%{challenges: %{records: %{^id => %{unlocked: true}}}}, challenges(key, guid))

  defp running(key, guid, id),
    do: get_in(challenges(key, guid), [Access.key(:challenges), Access.key(:active), id])

  defp position(%{entity: %{position: {_, _, _} = p}}), do: p
  defp position(%{entity: %{position: [x, y, z]}}), do: {x, y, z}

  test "the Prospector Plot: its units on plot 6, Gold Grab unlocked on the plot, started by the Detonator",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "6", "283"], state)

    assert wait_until(
             fn ->
               length(units(key, @detonator)) == 1 and length(units(key, @mine_spot)) == 2
             end,
             5_000
           )

    %{6 => %{area: area, challenges: [@gold_grab]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    for c <- units(key, @detonator) ++ units(key, @mine_spot),
        do: assert(PlugChallenges.inside?(area, position(c)))

    # Off the plot (the residence's entrance): not unlocked, however long the player stands there.
    Process.sleep(1_200)
    refute unlocked?(key, guid, @gold_grab)

    [detonator] = units(key, @detonator)
    {x, y, z} = position(detonator)
    Instance.player_moved(key, guid, {x + 0.5, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @gold_grab) end, 3_000)

    me = self()
    handler = "gold-grab-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :script, :creature_spell],
      fn _event, _m, meta, _ -> send(me, {:creature_spell, meta.creature_id, meta.spell4_id}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    Instance.activate_unit(key, guid, detonator.entity.guid, :cast)
    assert wait_until(fn -> running(key, guid, @gold_grab) != nil end, 4_000)

    # The Mine Spots wake and channel their explosions.
    assert wait_until(
             fn ->
               zone_state(key)
               |> Map.get(:scripts)
               |> Map.get(:instances)
               |> Enum.count(fn {k, i} ->
                 match?({:creature, _, BezgelorWorld.Scripts.Housing.GoldGrabMineSpot}, k) and
                   i.state.blasting
               end) == 2
             end,
             3_000
           )

    # Their channel sets the charges off (each after its 2 s telegraph) ...
    assert spell_from(@mine_spot, GoldGrab.explosions(), 5_000) in GoldGrab.explosions()

    # ... which leave nuggets (one in ten), and walking onto one counts it.
    assert wait_until(fn -> units(key, @nugget) != [] end, 15_000)
    [nugget | _] = units(key, @nugget)
    assert PlugChallenges.inside?(area, position(nugget))
    Instance.player_moved(key, guid, position(nugget), nil)

    assert wait_until(
             fn -> match?(%{count: n} when n >= 1, running(key, guid, @gold_grab)) end,
             2_000
           )

    assert wait_until(
             fn -> nugget.entity.guid not in Enum.map(units(key, @nugget), & &1.entity.guid) end,
             2_000
           )
  end

  test "the Moonshiner Cabin: jumps in the vat start and count the brew, its stations count in order",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "261", "2"], state)

    assert wait_until(
             fn -> length(units(key, @vat)) == 1 and length(units(key, @spigot)) == 1 end,
             5_000
           )

    [vat] = units(key, @vat)
    {x, y, z} = position(vat)

    # Two jumps on the grapes: the first starts it, both count.
    Instance.player_moved(key, guid, {x, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @hooch) end, 3_000)

    jump = fn ->
      Process.sleep(450)
      Instance.player_moved(key, guid, {x, y + 1.5, z}, nil)
      Process.sleep(450)
      Instance.player_moved(key, guid, {x, y, z}, nil)
    end

    for _ <- 1..2, do: jump.()
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @hooch)) end, 3_000)
    :ok = Instance.activity(key, {:challenge, guid, :advance, @hooch, 17})

    plot =
      HousingPlugs.challenge_plots(zone_state(key))
      |> Enum.find_value(fn {i, p} -> if p.plug == 261, do: i end)

    signal = fn station ->
      trigger(key, "HoochVat", :on_signal, [
        :hooch_used,
        %{player: guid, station: station, plot: plot}
      ])
    end

    [spigot] = units(key, @spigot)
    drain = 626_205

    # At 19 the spigot is out of turn: the Datachron says that the grapes come first.
    signal.(@spigot)
    assert said(626_208, vat.entity.guid, 1_000)
    refute said(drain, spigot.entity.guid, 0)
    assert running(key, guid, @hooch).count == 19

    # The 20th jump sends the player to the spigot. A further jump and the bucket out of turn count
    # nothing, and each has it said again.
    jump.()
    assert said(drain, spigot.entity.guid, 2_000), "nothing said at 20"
    assert running(key, guid, @hooch).count == 20

    jump.()
    assert said(drain, spigot.entity.guid, 2_000), "nothing said at a jump after the 20th"
    signal.(48_559)
    assert said(drain, spigot.entity.guid, 1_000), "nothing said at the bucket out of turn"
    assert running(key, guid, @hooch).count == 20

    signal.(@spigot)
    assert wait_until(fn -> running(key, guid, @hooch).count == 21 end, 2_000)
    assert BathtubHooch.turn(21, 48_559, nil) == {:ok, nil}

    # The still out of turn: the Datachron says the bucket's step again, and nothing counts; the
    # bucket then counts.
    signal.(39_158)
    Process.sleep(200)
    assert running(key, guid, @hooch).count == 21

    signal.(48_559)
    assert wait_until(fn -> running(key, guid, @hooch).count == 22 end, 2_000)
  end

  test "the Moonshiner Cabin: every station pressed through the client's window counts, also twice in a row (report 3630)",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "261", "2"], state)
    stations = [@spigot, 48_559, 39_158, 48_562, 48_563]

    assert wait_until(
             fn -> Enum.all?([@vat | stations], &(length(units(key, &1)) == 1)) end,
             5_000
           )

    [vat] = units(key, @vat)
    {x, y, z} = position(vat)
    Instance.player_moved(key, guid, {x, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @hooch) end, 3_000)
    Process.sleep(450)
    Instance.player_moved(key, guid, {x, y + 1.5, z}, nil)
    Process.sleep(450)
    Instance.player_moved(key, guid, {x, y, z}, nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @hooch)) end, 3_000)
    :ok = Instance.activity(key, {:challenge, guid, :advance, @hooch, 19})

    # The Spigot and the Bucket have plain spells; the other three open the client's window.
    press_station(key, guid, @spigot)
    assert wait_until(fn -> running(key, guid, @hooch).count == 21 end, 4_000)
    press_station(key, guid, 48_559)
    assert wait_until(fn -> running(key, guid, @hooch).count == 22 end, 5_000)

    # The Still, then the four prompts: the same station again, both others, and the last one twice.
    for {station, prompted, count} <- [
          {39_158, 39_158, 23},
          {39_158, 48_562, 24},
          {48_562, 48_563, 25},
          {48_563, 48_563, 26}
        ] do
      pass_window(key, guid, station)

      assert wait_until(fn -> running(key, guid, @hooch).count == count end, 3_000),
             "#{station} did not count to #{count}: #{inspect(running(key, guid, @hooch))}"

      assert Map.has_key?(script_state(key, "HoochVat").prompt, guid)
      prompt(key, guid, prompted)
    end

    pass_window(key, guid, 48_563)
    assert wait_until(fn -> running(key, guid, @hooch) == nil end, 3_000)
    assert completed?(key, guid, @hooch)
  end

  # The player walks up to the plot's only unit of `station` and uses it; the unit's guid.
  defp press_station(key, guid, station) do
    [unit] = units(key, station)
    {x, y, z} = position(unit)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    refute hidden?(key, guid, unit), "#{station} is out of the player's view"
    spent = Map.get(zone_state(key).player_info[guid], :hidden_units, MapSet.new())
    refute unit.entity.guid in spent, "#{station} is taken for used up"
    flush_spell_starts()
    Instance.activate_unit(key, guid, unit.entity.guid, :cast, 1)
    unit.entity.guid
  end

  # Used, and its window passed as the client answers it: started (3), then succeeded (1).
  defp pass_window(key, guid, station) do
    target = press_station(key, guid, station)

    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        %{server_unique_id: cast_id, primary_target_id: ^target} = SpellPacketDecode.start(bin)
        Instance.client_side_interaction(key, guid, cast_id, 3)
        Instance.client_side_interaction(key, guid, cast_id, 1)
    after
      3_000 -> flunk("no ServerSpellStart at #{station}")
    end
  end

  # The unit the brew asks for next, chosen by the test instead of at random.
  defp prompt(key, guid, station) do
    in_zone(key, fn state ->
      update_in(state, [Access.key(:scripts), Access.key(:instances)], fn instances ->
        Map.new(instances, fn
          {k, %{state: %{prompt: %{^guid => _}} = s} = i} -> {k, %{i | state: put_in(s.prompt[guid], station)}}
          other -> other
        end)
      end)
    end)

    assert script_state(key, "HoochVat").prompt[guid] == station
  end

  test "the Whirlwind: its funnel launches a player, and a crystal touched starts and counts Rider on the Storm",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "2", "212"], state)

    assert wait_until(
             fn -> length(units(key, @funnel)) == 1 and length(units(key, @crystal)) == 24 end,
             5_000
           )

    %{2 => %{area: area, challenges: [@rider]}} = HousingPlugs.challenge_plots(zone_state(key))

    for c <- units(key, @funnel) ++ units(key, @crystal),
        do: assert(PlugChallenges.inside?(area, position(c)))

    # Into the funnel's foot: it casts Dust Devil Swoop on the player, whose launch row (ForcedMove
    # kind 11) is listed for the player's own client to jump; the server does not move the player.
    trace_rows(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))
    [funnel] = units(key, @funnel)
    {fx, fy, fz} = position(funnel)
    at_foot = {fx + 1.0, fy, fz}
    Instance.player_moved(key, guid, at_foot, nil)

    assert launched(guid) == RiderOnTheStorm.swoop()
    assert zone_state(key).entities[guid].position == at_foot

    # The swoop's rows run 1 ms after its cast (delayTime 1), on a timer of the zone's own.
    assert wait_until(
             fn ->
               BezgelorWorld.Script.Context.has_aura?(
                 %BezgelorWorld.Script.Context{z: zone_state(key)},
                 guid,
                 RiderOnTheStorm.swoop()
               )
             end,
             1_000
           )

    # A crystal flown through between two position updates starts the challenge and counts one; a
    # second counts two; the first, flown through again, counts nothing (it is out of the player's
    # sight). Standing at a crystal's unit, under its model, takes nothing.
    [first, second, third | _] = units(key, @crystal)
    fly_through(key, guid, first, {fx, fy, fz})
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @rider)) end, 3_000)

    # Taken, it plays the glow and the sound of Algoroc's Loftite crystals for its taker: the player
    # casts the spell on itself for its visuals alone, and its Go lists the player as the target
    # (0x4, with which the client plays the spell's target visuals) with no effect.
    assert %{flags: flags, effects: []} = self_entry(guid, RiderOnTheStorm.crystal_visual())
    assert Bitwise.band(flags, 0x4) != 0

    fly_through(key, guid, second, {fx, fy, fz})
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @rider)) end, 3_000)

    fly_through(key, guid, first, {fx, fy, fz})
    Instance.player_moved(key, guid, position(third), nil)
    Process.sleep(600)
    assert running(key, guid, @rider).count == 2
  end

  # Out from the funnel's axis across a crystal's model, 5 m each side of it (out of its reach at
  # both updates), then down to the plot's ground away from the funnel. The crystals of a ring are
  # 5 m apart: a path out from the axis passes 4.6 m from the next ones. Up to the first point and
  # down from the last one are relocations (over 20 m), which count only where they end.
  defp fly_through(key, guid, crystal, {fx, fy, fz}) do
    {x, y, z} = position(crystal)
    y = y + RiderOnTheStorm.crystal_height()
    out = :math.sqrt((x - fx) ** 2 + (z - fz) ** 2)
    {ux, uz} = {(x - fx) / out, (z - fz) / out}
    Instance.player_moved(key, guid, {x - 5.0 * ux, y, z - 5.0 * uz}, nil)
    Instance.player_moved(key, guid, {x + 5.0 * ux, y, z + 5.0 * uz}, nil)
    Instance.player_moved(key, guid, {fx + 12.0, fy, fz + 12.0}, nil)
  end

  # Player `guid`'s entry in the ServerSpellGo of its cast of `spell4_id` (the packets reach the
  # player's connection, the test process), or nil when no such cast started within a second.
  defp self_entry(guid, spell4_id) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{spell4_id: ^spell4_id, caster_id: ^guid, server_unique_id: id} -> go_entry(id, guid)
          _ -> self_entry(guid, spell4_id)
        end
    after
      1_000 -> nil
    end
  end

  defp go_entry(id, guid, within \\ 1_000) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_go, bin}} ->
        case SpellPacketDecode.go(bin) do
          %{server_unique_id: ^id, targets: targets} -> Enum.find(targets, &(&1.unit_id in List.wrap(guid)))
          _ -> go_entry(id, guid, within)
        end
    after
      within -> nil
    end
  end

  # The ForcedMove rows (effect type 3) the zone works out: a trace copies the units
  # (BezgelorWorld.Zone.TrampolinePadsZoneTest).
  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # The spell of the next kind 11 or 12 row listed for player `guid`, or nil.
  defp launched(guid) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        row_spell(targets, guid) || launched(guid)
    after
      5_000 -> nil
    end
  end

  defp row_spell(targets, guid) do
    Enum.find_value(targets, fn %{unit: unit, effects: effects} ->
      unit.guid == guid and
        Enum.find_value(effects, fn
          %{entry: %{effectType: 3, dataBits00: kind, spellId: spell}} when kind in [11, 12] -> spell
          _ -> nil
        end)
    end)
  end

  test "the Weather Control Station: the boost on the plot, the container starts the storm, six strikes in a row fail it",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "3", "349"], state)

    assert wait_until(
             fn ->
               length(units(key, @container)) == 1 and length(units(key, @strike_unit)) == 8
             end,
             5_000
           )

    %{3 => %{area: area, challenges: [@storm]}} = HousingPlugs.challenge_plots(zone_state(key))
    [container] = units(key, @container)
    {cx, cy, cz} = position(container)
    assert PlugChallenges.inside?(area, {cx, cy, cz})

    # On the platform beside the container: the Weatherman Utility Boost.
    Instance.player_moved(key, guid, {cx + 1.5, cy - 1.0, cz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @storm) end, 3_000)
    assert wait_until(fn -> boosted?(key, guid) end, 3_000)

    # Using the container starts the challenge.
    use_container(key, guid)
    assert wait_until(fn -> running(key, guid, @storm) != nil end, 3_000)

    # Five strikes, a discharge, then five more: still running.
    landed = fn n ->
      for _ <- 1..n, do: trigger(key, "ElectrostaticContainer", :on_timer, [:landed, nil])
    end

    landed.(5)
    use_container(key, guid)
    Process.sleep(200)
    landed.(5)
    Process.sleep(200)
    assert running(key, guid, @storm) != nil

    # The sixth in a row overloads the container: the challenge fails and the player is thrown off
    # the platform onto the plot's ground.
    landed.(1)
    assert wait_until(fn -> running(key, guid, @storm) == nil end, 3_000)

    assert wait_until(
             fn ->
               {_, y, _} = zone_state(key).entities[guid].position
               abs(y - area.y) < 0.5
             end,
             3_000
           )

    # Off the plot: the boost goes.
    Instance.player_moved(key, guid, {area.x_max + 20.0, area.y, area.z_max + 20.0}, nil)
    assert wait_until(fn -> not boosted?(key, guid) end, 3_000)
  end

  test "Grounding the Storm completes when it is survived", %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "3", "349"], state)
    assert wait_until(fn -> length(units(key, @container)) == 1 end, 5_000)

    [container] = units(key, @container)
    {cx, cy, cz} = position(container)
    Instance.player_moved(key, guid, {cx + 1.5, cy - 1.0, cz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @storm) end, 3_000)

    me = self()
    handler = "storm-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :script, :creature_spell],
      fn _event, _m, meta, _ -> send(me, {:creature_spell, meta.creature_id, meta.spell4_id}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    use_container(key, guid)
    assert wait_until(fn -> running(key, guid, @storm) != nil end, 3_000)

    # Lightning strikes the platform: a Lightning Strike unit casts the 3 s strike.
    assert spell_from(@strike_unit, [42_764], 6_000) == 42_764

    trigger(key, "ElectrostaticContainer", :on_timer, [{:survived, guid}, nil])
    assert wait_until(fn -> running(key, guid, @storm) == nil end, 3_000)

    assert match?(
             %{challenges: %{records: %{@storm => %{completion_count: n}}}} when n >= 1,
             challenges(key, guid)
           )
  end

  test "the Cubig Feeder: the feeder starts When Cubigs Fly and brings the Bigpig, whose bounce and the Cubigs' count",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "4", "141"], state)

    assert wait_until(
             fn ->
               length(units(key, @feeder)) == 1 and length(units(key, @spawnpoint)) == 1 and
                 length(units(key, @flying_cubig)) == 16 and
                 length(units(key, @golden_cubig)) == 1
             end,
             5_000
           )

    %{4 => %{area: area, challenges: [@cubigs]}} = HousingPlugs.challenge_plots(zone_state(key))

    for c <- units(key, @feeder) ++ units(key, @flying_cubig) ++ units(key, @golden_cubig),
        do: assert(PlugChallenges.inside?(area, position(c)))

    # Beside the feeder: unlocked; no Bigpig before the challenge runs. The feeder unit is the
    # invisible man (the plot's map draws the feeder).
    [feeder] = units(key, @feeder)
    assert feeder.entity.display_info == PlugChallenges.invisible_display()

    {fx, fy, fz} = position(feeder)
    away = {fx + 7.0, fy, fz + 7.0}
    Instance.player_moved(key, guid, {fx + 1.5, fy, fz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @cubigs) end, 3_000)
    assert units(key, @bigpig) == []

    # The feeder's timing window passed: the challenge starts and the Bigpig lies at its spawn point.
    use_feeder(key, guid)
    assert wait_until(fn -> running(key, guid, @cubigs) != nil end, 3_000)
    assert wait_until(fn -> length(units(key, @bigpig)) == 1 end, 3_000)
    [bigpig] = units(key, @bigpig)
    [spawnpoint] = units(key, @spawnpoint)
    assert position(bigpig) == position(spawnpoint)

    # Into the Bigpig's body: it casts Cubig Bounce, whose launch row the player's client jumps, and
    # Safe Fall comes with it.
    trace_rows(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))
    {bx, by, bz} = position(bigpig)
    Instance.player_moved(key, guid, {bx + 2.0, by, bz}, nil)
    assert launched_by(guid, WhenCubigsFly.bounce())
    assert wait_until(fn -> has_aura?(key, guid, @safe_fall) end, 3_000)
    Instance.player_moved(key, guid, away, nil)

    # A Flying Cubig flown through counts one and bounces the player on; flown through again a
    # moment later it counts nothing (it is out of the player's sight); the Golden Cubig counts three.
    [first | _] = units(key, @flying_cubig)
    fly_through_cubig(key, guid, first, away)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @cubigs)) end, 3_000)
    assert launched_by(guid, WhenCubigsFly.cubig_bounce())
    assert wait_until(fn -> hidden?(key, guid, first) end, 3_000)

    Process.sleep(600)
    fly_through_cubig(key, guid, first, away)
    Process.sleep(600)
    assert running(key, guid, @cubigs).count == 1

    [golden] = units(key, @golden_cubig)
    fly_through_cubig(key, guid, golden, away)
    assert wait_until(fn -> match?(%{count: 4}, running(key, guid, @cubigs)) end, 3_000)

    # No one runs it any more: the Bigpig goes; the Cubigs stay.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @cubigs, 1})
    assert wait_until(fn -> units(key, @bigpig) == [] end, 3_000)
    assert length(units(key, @flying_cubig)) == 16
  end

  # Up through a Cubig's body (its model drawn `cubig_height` above its unit), from 5 m under it to
  # 5 m over it, then back to the ground at `away`.
  defp fly_through_cubig(key, guid, cubig, away) do
    {x, y, z} = position(cubig)
    y = y + WhenCubigsFly.cubig_height()
    Instance.player_moved(key, guid, {x, y - 5.0, z}, nil)
    Instance.player_moved(key, guid, {x, y + 5.0, z}, nil)
    Instance.player_moved(key, guid, away, nil)
  end

  # Is `unit` out of player `guid`'s sight, by a script (`{:hide_from, ...}`)?
  defp hidden?(key, guid, unit),
    do:
      unit.entity.guid in Map.get(zone_state(key).player_info[guid], :script_hidden, MapSet.new())

  defp use_feeder(key, guid),
    do:
      trigger(key, "CubigFeeder", :on_activate, [
        %{guid: guid},
        %{creature_id: @feeder},
        :activate
      ])

  # Is a kind 11 row of `spell` listed for player `guid` within 5 s (other launches skipped)?
  defp launched_by(guid, spell) do
    case launched(guid) do
      ^spell -> true
      nil -> false
      _other -> launched_by(guid, spell)
    end
  end

  test "the Ice Pond: the scanner starts Ice Anomalies, the ice is slippery, an anomaly run into counts and moves on",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "366", "2"], state)
    assert wait_until(fn -> length(units(key, @scanner)) == 1 end, 5_000)

    %{1 => %{area: %{discs: [_ | _]} = area, challenges: [@anomalies]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    [scanner] = units(key, @scanner)
    {sx, sy, sz} = position(scanner)
    assert PlugChallenges.inside?(area, {sx, sy, sz})

    # Beside the scanner, on the grass: unlocked, not slippery.
    Instance.player_moved(key, guid, {sx + 1.0, sy, sz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @anomalies) end, 3_000)
    Process.sleep(600)
    refute has_aura?(key, guid, IceAnomalies.slippery())

    # The scan starts the challenge; an anomaly appears over the ice, for this player alone.
    trigger(key, "AnomalyScanner", :on_activate, [
      %{guid: guid},
      %{creature_id: @scanner},
      :activate
    ])

    assert wait_until(fn -> running(key, guid, @anomalies) != nil end, 3_000)
    assert wait_until(fn -> length(units(key, @anomaly)) == 1 end, 3_000)
    [anomaly] = units(key, @anomaly)
    spots = IceAnomalies.spots(area)
    assert position(anomaly) in spots
    assert Map.get(anomaly.spawn_def, :only_for) == guid

    # On the ice, away from it: Slippery Ice; back on the grass, it goes.
    {ax, _ay, az} = position(anomaly)

    {ix, _, iz} =
      Enum.find(spots, fn {x, _, z} -> (x - ax) ** 2 + (z - az) ** 2 > 36.0 end)

    Instance.player_moved(key, guid, {ix, area.y, iz}, nil)
    assert wait_until(fn -> has_aura?(key, guid, IceAnomalies.slippery()) end, 3_000)
    Instance.player_moved(key, guid, {sx + 1.0, sy, sz}, nil)
    assert wait_until(fn -> not has_aura?(key, guid, IceAnomalies.slippery()) end, 3_000)

    # Run into it on the ice under its light: one counted, its snow burst plays on the player (a
    # visual-only cast that lists the player as its target, flag 0x4, with no effect), and the
    # next appears elsewhere on the ice.
    Instance.player_moved(key, guid, {ax, area.y, az}, nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @anomalies)) end, 3_000)
    assert %{flags: flags, effects: []} = self_entry(guid, IceAnomalies.burst())
    assert Bitwise.band(flags, 0x4) != 0

    assert wait_until(
             fn ->
               match?([%{entity: %{guid: g}}] when g != anomaly.entity.guid, units(key, @anomaly))
             end,
             3_000
           )

    [next] = units(key, @anomaly)
    {nx, _, nz} = position(next)
    assert :math.sqrt((nx - ax) ** 2 + (nz - az) ** 2) >= IceAnomalies.hop_m()

    # No one runs it any more: the anomaly goes.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @anomalies, 1})
    assert wait_until(fn -> units(key, @anomaly) == [] end, 3_000)
  end

  test "the Eldan Excavation: the Research Desk starts Cracking the Code, its units count in the code's order",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "306", "2"], state)

    assert wait_until(
             fn ->
               Enum.all?([@desk | CrackingTheCode.units()], &(length(units(key, &1)) == 1))
             end,
             5_000
           )

    %{1 => %{area: area, challenges: [@code]}} = HousingPlugs.challenge_plots(zone_state(key))

    for id <- [@desk | CrackingTheCode.units()],
        [unit] = units(key, id),
        do: assert(PlugChallenges.inside?(area, position(unit)))

    [desk] = units(key, @desk)
    {dx, dy, dz} = position(desk)
    Instance.player_moved(key, guid, {dx + 1.0, dy, dz - 1.0}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @code) end, 3_000)

    # The four units start nothing (the client lets them be used only while the challenge runs);
    # the desk starts it, counts nothing, and the code waits for the machine first.
    for unit <- CrackingTheCode.units(), do: use_code(key, guid, unit)
    Process.sleep(300)
    assert running(key, guid, @code) == nil

    use_code(key, guid, @desk)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @code)) end, 3_000)
    assert wait_until(fn -> match?([@machine, _, _, _], code_waiting(key, guid)) end, 2_000)

    # The desk again, while it runs: nothing.
    use_code(key, guid, @desk)
    Process.sleep(300)
    assert running(key, guid, @code).count == 0
    assert [@machine | _] = code_waiting(key, guid)

    use_code(key, guid, @machine)
    assert wait_until(fn -> match?(%{count: 3}, running(key, guid, @code)) end, 3_000)

    # The round waits for the other three, one at a time: the machine and the units after the
    # awaited one count nothing; each awaited one counts its points.
    [next, later, last] = code_waiting(key, guid)
    assert Enum.sort([next, later, last]) == Enum.sort(CrackingTheCode.units() -- [@machine])

    for out_of_turn <- [@machine, later, last], do: use_code(key, guid, out_of_turn)
    Process.sleep(300)
    assert running(key, guid, @code).count == 3

    count =
      Enum.reduce([next, later, last], 3, fn unit, count ->
        use_code(key, guid, unit)
        count = count + CrackingTheCode.points(unit)
        assert wait_until(fn -> running(key, guid, @code).count == count end, 2_000)
        count
      end)

    # Then a new round, the machine first.
    assert [@machine | _] = code_waiting(key, guid)
    use_code(key, guid, @machine)
    assert wait_until(fn -> running(key, guid, @code).count == count + 3 end, 2_000)
  end

  # A unit of the Eldan Excavation used, its client-side interaction passed.
  defp use_code(key, guid, @machine),
    do:
      trigger(key, "DecryptionMachine", :on_activate, [
        %{guid: guid},
        %{creature_id: @machine},
        :activate
      ])

  defp use_code(key, guid, unit),
    do: trigger(key, "CodeObject", :on_activate, [%{guid: guid}, %{creature_id: unit}, :activate])

  # The units the code waits for, in order (the machine's script's state).
  defp code_waiting(key, guid), do: script_state(key, "DecryptionMachine").waiting[guid]

  defp script_state(key, name) do
    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == name))
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  test "the Lopp Party: the incense starts Shiny Vind Chase, a vind run into counts while its spell is on the player",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "344", "2"], state)
    assert wait_until(fn -> length(units(key, @incense)) == 1 end, 5_000)

    %{1 => %{area: area, challenges: [@vind_chase]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    # The incense unit is the invisible man (the plot's map draws the hookah).
    [incense] = units(key, @incense)
    assert incense.entity.display_info == PlugChallenges.invisible_display()
    assert PlugChallenges.inside?(area, position(incense))

    {ix, iy, iz} = position(incense)
    Instance.player_moved(key, guid, {ix, iy, iz + 1.5}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @vind_chase) end, 3_000)
    assert units(key, @vind) == []

    # The incense starts it: a vind at each spot, for this player alone, and its spell on the player.
    use_incense(key, guid)
    assert wait_until(fn -> running(key, guid, @vind_chase) != nil end, 3_000)
    spots = ShinyVindChase.places(area)
    assert wait_until(fn -> length(units(key, @vind)) == length(spots) end, 3_000)

    for vind <- units(key, @vind) do
      assert position(vind) in spots
      assert Map.get(vind.spawn_def, :only_for) == guid
    end

    assert wait_until(fn -> has_aura?(key, guid, ShinyVindChase.incense_spell()) end, 3_000)

    # Run into one: it counts and is gone. (The nearest: one that is passed on the way to another counts too.)
    first = nearest_vind(key, incense)
    Instance.player_moved(key, guid, position(first), nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @vind_chase)) end, 3_000)
    assert wait_until(fn -> length(units(key, @vind)) == length(spots) - 1 end, 3_000)
    Instance.player_moved(key, guid, {ix, iy, iz + 1.5}, nil)

    # Without the spell the vinds are out of the player's sight, and one run into counts nothing.
    {:ok, _} = Instance.clear_auras(key, guid)
    second = nearest_vind(key, incense)
    assert wait_until(fn -> hidden?(key, guid, second) end, 3_000)
    Instance.player_moved(key, guid, position(second), nil)
    Process.sleep(600)
    assert running(key, guid, @vind_chase).count == 1

    # The incense again: the spell is back, the vinds too, and that one counts.
    Instance.player_moved(key, guid, {ix, iy, iz + 1.5}, nil)
    use_incense(key, guid)
    assert wait_until(fn -> has_aura?(key, guid, ShinyVindChase.incense_spell()) end, 3_000)
    assert wait_until(fn -> not hidden?(key, guid, second) end, 3_000)
    Instance.player_moved(key, guid, position(second), nil)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @vind_chase)) end, 3_000)

    # No one runs it any more: the vinds go.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @vind_chase, 1})
    assert wait_until(fn -> units(key, @vind) == [] end, 3_000)
  end

  defp nearest_vind(key, incense) do
    {x, _, z} = position(incense)

    Enum.min_by(units(key, @vind), fn vind ->
      {vx, _, vz} = position(vind)
      :math.pow(vx - x, 2) + :math.pow(vz - z, 2)
    end)
  end

  defp use_incense(key, guid),
    do:
      trigger(key, "CelebratoryIncense", :on_activate, [
        %{guid: guid},
        %{creature_id: @incense},
        :activate
      ])

  test "the Bone Pit: the zapper starts That's the Spirit!, a spirit selected is dragged to a trapper and counts",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "5", "128"], state)

    assert wait_until(
             fn ->
               length(units(key, @zapper)) == 1 and
                 length(Enum.flat_map(ThatsTheSpirit.trappers(), &units(key, &1))) == 3 and
                 length(units(key, @spirit)) == ThatsTheSpirit.spirit_count()
             end,
             5_000
           )

    %{5 => %{area: area, challenges: [@spirits]}} = HousingPlugs.challenge_plots(zone_state(key))
    trappers = Enum.flat_map(ThatsTheSpirit.trappers(), &units(key, &1))

    for u <- units(key, @zapper) ++ units(key, @spirit) ++ trappers,
        do: assert(PlugChallenges.inside?(area, position(u)))

    [zapper] = units(key, @zapper)
    {zx, zy, zz} = position(zapper)
    Instance.player_moved(key, guid, {zx + 1.0, zy, zz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @spirits) end, 3_000)

    # A spirit selected before the challenge runs is not zapped.
    [spirit | _] = units(key, @spirit)
    Instance.set_target(key, guid, spirit.entity.guid)
    Process.sleep(500)
    assert script_state(key, "SpiritZapper").drags == %{}

    # The zapper starts it and gives the gun; the spirit selected is zapped and follows.
    use_zapper(key, guid)
    assert wait_until(fn -> running(key, guid, @spirits) != nil end, 3_000)
    assert wait_until(fn -> has_aura?(key, guid, ThatsTheSpirit.equipped()) end, 3_000)

    # (the aura's DisguiseOutfit puts its ItemDisplay, a two-handed rifle, in the main weapon's slot)
    assert {20, 2332, 0} in OutfitAuras.outfit_visuals(zone_state(key).player_info[guid])
    assert zap_started?(guid, spirit.entity.guid)
    assert %{^guid => %{spirit: dragged}} = script_state(key, "SpiritZapper").drags
    assert dragged == spirit.entity.guid

    # To a trapper: the spirit is taken and counts.
    [trapper, other | _] = trappers
    {tx, ty, tz} = position(trapper)
    Instance.player_moved(key, guid, {tx + 1.0, ty, tz}, nil)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @spirits)) end, 5_000)
    # (the trapper goes dark: its model's first state)
    assert stand_state_sent?(trapper.entity.guid, PlugChallenges.trapper_dark(), 3_000)
    # (still selected as it goes, it is not zapped again)
    refute match?(%{^guid => %{spirit: ^dragged}}, script_state(key, "SpiritZapper").drags)

    assert wait_until(
             fn -> Enum.all?(units(key, @spirit), &(&1.entity.guid != dragged)) end,
             3_000
           )

    # The next one to the same trapper, dark now: in its reach it counts nothing; to another, it
    # counts (zapped again, still selected, if its drag ran out).
    Instance.player_moved(key, guid, {zx + 1.0, zy, zz}, nil)
    [next | _] = units(key, @spirit)
    Instance.set_target(key, guid, next.entity.guid)
    next_guid = next.entity.guid

    assert wait_until(
             fn ->
               match?(%{^guid => %{spirit: ^next_guid}}, script_state(key, "SpiritZapper").drags)
             end,
             3_000
           )

    Instance.player_moved(key, guid, {tx + 1.0, ty, tz}, nil)

    assert wait_until(
             fn ->
               BezgelorWorld.Script.Context.distance(spirit_at(key, next), {tx, ty, tz}) <=
                 ThatsTheSpirit.trap_range()
             end,
             5_000
           )

    Process.sleep(3 * ThatsTheSpirit.watch_ms())
    assert running(key, guid, @spirits).count == 1

    {ox, oy, oz} = position(other)
    Instance.player_moved(key, guid, {ox + 1.0, oy, oz}, nil)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @spirits)) end, 10_000)

    # The first trapper is lit again once its dark time is over.
    assert stand_state_sent?(
             trapper.entity.guid,
             PlugChallenges.trapper_lit(),
             ThatsTheSpirit.dark_ms() + 3_000
           )

    # No one runs it any more: the gun goes.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @spirits, 1})
    assert wait_until(fn -> not has_aura?(key, guid, ThatsTheSpirit.equipped()) end, 3_000)
  end

  # Where a spirit is now, on its way (its last move's start and end are stored).
  defp spirit_at(key, spirit) do
    zs = zone_state(key)
    now = System.monotonic_time(:millisecond)

    case BezgelorWorld.Zone.Creatures.get(zs.zone_creatures, spirit.entity.guid, now) do
      %{entity: %{position: {_, _, _} = p}} -> p
      _ -> {1.0e9, 0.0, 1.0e9}
    end
  end

  defp use_zapper(key, guid),
    do:
      trigger(key, "SpiritZapper", :on_activate, [
        %{guid: guid},
        %{creature_id: @zapper},
        :plain
      ])

  # Was the unit's StandState `stand_state` sent to the player within `timeout` ms
  # (ServerEntityStandState: the unit id, then the state in 4 bits)?
  defp stand_state_sent?(unit, stand_state, timeout) do
    receive do
      {:"$gen_cast",
       {:send_packet, :server_entity_stand_state, <<^unit::little-32, b, _::binary>>}}
      when Bitwise.band(b, 0xF) == stand_state ->
        true
    after
      timeout -> false
    end
  end

  # Did the player start a cast of the Spirit Zapper at `target` within 3 s (ServerSpellStart)?
  defp zap_started?(guid, target) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{spell4_id: 40_716, caster_id: ^guid, primary_target_id: ^target} -> true
          _ -> zap_started?(guid, target)
        end
    after
      3_000 -> false
    end
  end

  defp has_aura?(key, guid, spell),
    do:
      BezgelorWorld.Script.Context.has_aura?(
        %BezgelorWorld.Script.Context{z: zone_state(key)},
        guid,
        spell
      )

  # The container's use is a rapid-tap window of the client's (ClientSideInteraction 58): the
  # zone counts it when the client answers, so the test calls the script as that answer would.
  defp use_container(key, guid),
    do:
      trigger(key, "ElectrostaticContainer", :on_activate, [
        %{guid: guid},
        %{creature_id: @container},
        :activate
      ])

  defp boosted?(key, guid),
    do:
      BezgelorWorld.Script.Context.has_aura?(
        %BezgelorWorld.Script.Context{z: zone_state(key)},
        guid,
        GroundingTheStorm.boost()
      )

  # The first of `spells` a `creature_id` unit executes within `timeout` ms (nil if none).
  defp spell_from(creature_id, spells, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      receive do
        {:creature_spell, ^creature_id, spell} -> spell
      after
        max(deadline - System.monotonic_time(:millisecond), 0) -> :timeout
      end
    end)
    |> Enum.find(&(&1 == :timeout or &1 in spells))
    |> then(&if(&1 == :timeout, do: nil, else: &1))
  end

  test "the Medical Station: a patient on each bed, a treatment passed starts and counts Medic!, a failed one does not",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "2", "181"], state)

    beds = Enum.to_list(56_195..56_199)
    assert wait_until(fn -> Enum.all?(beds, &(length(units(key, &1)) == 1)) end, 5_000)
    assert wait_until(fn -> length(patients(key)) == 5 end, 5_000)

    %{2 => %{area: area, challenges: [@medic]}} = HousingPlugs.challenge_plots(zone_state(key))

    # Each patient lies on its bed, in its pose.
    bed_spots = for id <- beds, [b] = units(key, id), do: position(b)

    for p <- patients(key) do
      assert PlugChallenges.inside?(area, position(p))
      assert position(p) in bed_spots

      assert %{stat_id: 12, value: Patient.pose(p.entity.creature_id)} in p.spawn_def.stat_overrides
    end

    [patient | _] = patients(key)
    {px, py, pz} = position(patient)
    Instance.player_moved(key, guid, {px - 1.5, py, pz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @medic) end, 3_000)

    # The minigame failed: nothing starts, the patient stays and cries out.
    since = System.system_time(:millisecond)
    cast_id = treat(key, guid, patient)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 0)
    _ = Instance.info(key)
    assert running(key, guid, @medic) == nil
    assert cried_out?(key, patient.entity.guid, since)
    assert patient.entity.guid in Enum.map(patients(key), & &1.entity.guid)

    # Passed: it starts the challenge and counts one; the patient stands up, at full health, and
    # its bed takes a new patient once it is gone.
    cast_id = treat(key, guid, patient)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @medic)) end, 3_000)

    assert stand_state_sent?(patient.entity.guid, 0, 2_000)

    assert match?(
             %{entity: %{health: h, max_health: h}},
             Enum.find(patients(key), &(&1.entity.guid == patient.entity.guid))
           )

    # Treated, it counts no more.
    cast_id = treat(key, guid, patient)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
    _ = Instance.info(key)
    assert running(key, guid, @medic).count == 1

    assert wait_until(
             fn -> patient.entity.guid not in Enum.map(patients(key), & &1.entity.guid) end,
             Patient.leave_ms() + 1_000
           )

    {_, refill_max} = Medic.refill_ms()

    assert wait_until(
             fn -> Enum.any?(patients(key), &(position(&1) == position(patient))) end,
             refill_max + 1_000
           )

    # Another patient, whatever its wound, counts one more.
    [other | _] = Enum.reject(patients(key), &(&1.entity.guid == patient.entity.guid))
    {ox, oy, oz} = position(other)
    Instance.player_moved(key, guid, {ox - 1.5, oy, oz}, nil)
    cast_id = treat(key, guid, other)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @medic)) end, 3_000)
  end

  test "Medic!: a patient nobody treats perishes, counts nothing and its bed takes a new one",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "2", "181"], state)
    assert wait_until(fn -> length(patients(key)) == 5 end, 8_000)

    [patient | _] = patients(key)
    {px, py, pz} = position(patient)
    Instance.player_moved(key, guid, {px - 1.5, py, pz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @medic) end, 3_000)

    patient_key = {:creature, patient.entity.guid, Patient}
    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.key == patient_key))
    Instance.scripts(key, {:trigger, id, :on_timer, [:perish, nil]})
    assert {:ok, %{state: :perished}} = Instance.scripts(key, {:state, id})
    assert stand_state_sent?(patient.entity.guid, 0, 1_000)

    # Its minigame passed after it perished: nothing.
    cast_id = treat(key, guid, patient)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
    _ = Instance.info(key)
    assert running(key, guid, @medic) == nil

    assert wait_until(
             fn -> patient.entity.guid not in Enum.map(patients(key), & &1.entity.guid) end,
             Patient.perish_ms() + 1_000
           )

    {_, refill_max} = Medic.refill_ms()

    assert wait_until(
             fn -> Enum.any?(patients(key), &(position(&1) == position(patient))) end,
             refill_max + 1_000
           )
  end

  defp patients(key), do: Enum.flat_map(Medic.patients(), &units(key, &1))

  # The patient's activate spell started at it (ServerSpellStart): its cast id, for the client's answers.
  defp treat(key, guid, patient) do
    flush_spell_starts()
    target = patient.entity.guid
    Instance.activate_unit(key, guid, target, :cast)

    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{server_unique_id: id, spell4_id: spell, primary_target_id: ^target}
          when spell in 62_679..62_681 ->
            id
        end
    after
      3_000 -> flunk("no ServerSpellStart of a patient's spell at #{target}")
    end
  end

  defp flush_spell_starts do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, _}} -> flush_spell_starts()
    after
      0 -> :ok
    end
  end

  # Did the patient say a line of pain since `since`, other than its moan (a moan also sets its timer again)?
  defp cried_out?(key, unit, since) do
    patient_key = {:creature, unit, Patient}

    entries =
      for %{key: ^patient_key, at: at} = e <- Instance.scripts(key, :log),
          at >= since,
          do: e.action

    says = Enum.count(entries, &match?({:say, :self, _}, &1))
    moans = Enum.count(entries, &match?({:timer, :moan, _}, &1))
    says > moans
  end

  test "the Flying Saucer: saucers beam up the pen's animals, a player under a beam starts Intercept the Ikthians, a release counts",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "3", "357"], state)

    assert wait_until(fn -> length(units(key, InterceptTheIkthians.controller())) == 1 end, 5_000)
    %{3 => %{area: area, challenges: [@ikthians]}} = HousingPlugs.challenge_plots(zone_state(key))

    # The herd stands in the pen.
    assert wait_until(fn -> length(animals(key)) == InterceptTheIkthians.herd() end, 3_000)
    for a <- animals(key), do: assert(PlugChallenges.inside?(area, position(a)))

    # Nobody plays: a saucer comes over an animal and its beam comes down.
    assert wait_until(fn -> abducted(key) != nil end, 6_000)
    {i, slot} = abducted(key)
    {x, y, z} = PlugChallenges.place(Enum.at(InterceptTheIkthians.spots(), i), area)

    assert wait_until(
             fn ->
               Enum.any?(units(key, InterceptTheIkthians.beam()), &(position(&1) == {x, y, z})) and
                 Enum.any?(units(key, InterceptTheIkthians.ship()), fn ship ->
                   {sx, sy, sz} = position(ship)
                   sx == x and sz == z and sy > y + 6.0
                 end)
             end,
             3_000
           )

    # Under it, on the ground: the challenge starts, and nothing breaks.
    Instance.player_moved(key, guid, {x + 0.5, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @ikthians) end, 3_000)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @ikthians)) end, 3_000)
    # Its hint goes to the Datachron, once a run.
    %{deadline: ends_at} = running(key, guid, @ikthians)

    assert wait_until(
             fn -> script_state(key, "IkthianAbductions").hinted[guid] == ends_at end,
             1_000
           )

    assert chat_sent?(1_000)
    Process.sleep(InterceptTheIkthians.reach_ms() + 300)
    assert slot_state(key, i).breaks == 0

    # Jumps in the beam at the animal: each a break, and the last one releases it.
    need = InterceptTheIkthians.breaks(slot.kind)

    for n <- 1..need do
      Instance.player_moved(key, guid, {x + 0.5, y + 1.0, z}, nil)
      assert wait_until(fn -> breaks_or_released(key, i) >= n end, 1_500)
      Instance.player_moved(key, guid, {x + 0.5, y, z}, nil)
      Process.sleep(InterceptTheIkthians.break_gap_ms() + 100)
    end

    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @ikthians)) end, 2_000)
    assert slot_state(key, i).phase == :released

    # The beam ends and the saucer leaves; the animal is gone a little later.
    assert wait_until(
             fn ->
               not Enum.any?(
                 units(key, InterceptTheIkthians.beam()),
                 &(position(&1) == {x, y, z})
               )
             end,
             1_000
           )

    assert wait_until(
             fn -> slot_state(key, i).phase != :released end,
             InterceptTheIkthians.released_ms() + 1_000
           )
  end

  # A Jabbit needs one break: the jump that starts the run releases it.
  test "Intercept the Ikthians: a Jabbit released by the very jump that starts the run counts", %{
    owner: owner,
    state: state
  } do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "3", "357"], state)
    assert wait_until(fn -> length(units(key, InterceptTheIkthians.controller())) == 1 end, 5_000)
    assert wait_until(fn -> abducted(key) != nil end, 6_000)
    [%{entity: %{guid: unit}}] = units(key, InterceptTheIkthians.controller())
    %{3 => %{area: area}} = HousingPlugs.challenge_plots(zone_state(key))
    {i, _slot} = abducted(key)
    down_since = System.monotonic_time(:millisecond) - InterceptTheIkthians.reach_ms() - 100

    script_states(key, unit, fn s ->
      update_in(s.slots[i], &%{&1 | kind: 42_306, beam_at: down_since})
    end)

    {x, y, z} = PlugChallenges.place(Enum.at(InterceptTheIkthians.spots(), i), area)
    assert running(key, guid, @ikthians) == nil
    Instance.player_moved(key, guid, {x + 0.5, y + 1.0, z}, nil)
    assert wait_until(fn -> running(key, guid, @ikthians) != nil end, 2_000)
    assert slot_state(key, i).phase == :released

    assert soon?(fn -> match?(%{count: 1}, running(key, guid, @ikthians)) end, 1_000),
           "the Jabbit released by the jump that started the run did not count"
  end

  # Did a chat line (ServerChat) reach the player within `timeout` ms?
  defp chat_sent?(timeout) do
    receive do
      {:"$gen_cast", {:send_packet, :server_chat, _}} -> true
    after
      timeout -> false
    end
  end

  defp animals(key), do: Enum.flat_map(InterceptTheIkthians.animals(), &units(key, &1))

  # An abduction whose animal is still on the ground and has no break: `{spot, slot}`, or nil.
  defp abducted(key) do
    script_state(key, "IkthianAbductions").slots
    |> Enum.find(fn {_, slot} -> slot.phase == :abducted end)
  end

  defp slot_state(key, i), do: script_state(key, "IkthianAbductions").slots[i]

  defp breaks_or_released(key, i) do
    case slot_state(key, i) do
      %{phase: :abducted, breaks: n} -> n
      %{phase: :released} -> 1_000
      _ -> 0
    end
  end

  test "the Garbage Dump: a dive's minigame passed throws the diver out by a treasure, whose kill counts its size",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "345", "2"], state)

    piles = Map.keys(DumpDiving.piles())
    assert wait_until(fn -> Enum.all?(piles, &(length(units(key, &1)) == 1)) end, 5_000)
    %{1 => %{area: area, challenges: [@dump]}} = HousingPlugs.challenge_plots(zone_state(key))
    for id <- piles, [p] = units(key, id), do: assert(PlugChallenges.inside?(area, position(p)))

    # At the chimney's pile: the challenge starts (the client offers the piles only while it runs).
    [pile] = units(key, 42_372)
    {x, y, z} = position(pile)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @dump)) end, 3_000)

    # "Enter The Pile!": seated, and the Highest minigame opens.
    cast_id = dive(key, guid, pile, 42_784)
    assert zone_state(key).player_info[guid].vehicle.guid == pile.entity.guid

    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)

    # Out of the pile, flown to its landing spot, and the Massive treasure lies by it.
    %{landing: landing, lies: lies} = DumpDiving.pile(42_372)
    assert wait_until(fn -> zone_state(key).player_info[guid].vehicle == nil end, 2_000)
    assert wait_until(fn -> length(units(key, 42_416)) == 1 end, 2_000)
    [treasure] = units(key, 42_416)
    {tx, _, tz} = PlugChallenges.place(lies, area)
    {ttx, _, ttz} = position(treasure)
    assert abs(tx - ttx) < 0.01 and abs(tz - ttz) < 0.01

    {lx, _, lz} = PlugChallenges.place(landing, area)

    assert wait_until(
             fn ->
               {px, _, pz} = zone_state(key).entities[guid].position
               abs(px - lx) < 0.5 and abs(pz - lz) < 0.5
             end,
             3_000
           )

    # Its kill counts 10, not one more.
    {:ok, :killed, _} = Instance.damage_creature(key, treasure.entity.guid, guid, 100_000_000)
    assert wait_until(fn -> match?(%{count: 10}, running(key, guid, @dump)) end, 2_000)
    Process.sleep(300)
    assert running(key, guid, @dump).count == 10
  end

  test "Dump Diving: a failed minigame throws the diver out with a Stinky monster, which counts one",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)

    {_reply, _state} = Commands.run(["plug", "1", "345", "2"], state)
    assert wait_until(fn -> length(units(key, 42_276)) == 1 end, 5_000)

    [pile] = units(key, 42_276)
    {x, y, z} = position(pile)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @dump)) end, 3_000)

    cast_id = dive(key, guid, pile, 42_745)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 0)

    assert wait_until(fn -> zone_state(key).player_info[guid].vehicle == nil end, 2_000)

    assert wait_until(
             fn -> Enum.flat_map(DumpDiving.stinkies(), &units(key, &1)) != [] end,
             2_000
           )

    assert units(key, 42_349) == []

    [stinky] = Enum.flat_map(DumpDiving.stinkies(), &units(key, &1))
    {:ok, :killed, _} = Instance.damage_creature(key, stinky.entity.guid, guid, 100_000_000)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @dump)) end, 2_000)

    # The pile can be used again at once.
    cast_id = dive(key, guid, pile, 42_745)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
    assert wait_until(fn -> length(units(key, 42_349)) == 1 end, 2_000)
  end

  test "Dump Diving: a pile whose diver climbed out by themself and into another has nothing more to do with them",
       %{
         owner: owner,
         state: state
       } do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "345", "2"], state)
    assert wait_until(fn -> length(units(key, 42_276)) == 1 end, 5_000)
    %{1 => %{area: area}} = HousingPlugs.challenge_plots(zone_state(key))
    [first] = units(key, 42_276)
    [second] = units(key, 42_371)
    {x, y, z} = position(first)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> running(key, guid, @dump) != nil end, 3_000)

    # Out of the first pile without an answer to its minigame, and into the second, of the same minigame.
    _ = dive(key, guid, first, 42_745)
    vehicle = fn -> zone_state(key).player_info[guid].vehicle end
    %{guid: seat, ride: ride} = vehicle.()

    send(
      GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))),
      {:vehicle_ride_over, guid, seat, ride}
    )

    assert wait_until(fn -> vehicle.() == nil end, 2_000)
    {x, y, z} = position(second)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    cast_id = dive(key, guid, second, 42_745)

    # The first one's time is up: they stay in the second.
    trigger_on(key, first.entity.guid, :on_timer, [{:eject, guid}, nil])

    assert match?(%{guid: seat} when seat == second.entity.guid, vehicle.()),
           "the first pile threw them out of the second"

    # The minigame passed: one treasure, the second pile's.
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
    assert wait_until(fn -> units(key, 42_349) != [] end, 2_000)
    Process.sleep(300)
    assert [treasure] = units(key, 42_349), "each pile threw out a treasure"
    {tx, _, tz} = position(treasure)
    {lx, _, lz} = PlugChallenges.place(DumpDiving.pile(42_371).lies, area)
    assert abs(tx - lx) < 0.01 and abs(tz - lz) < 0.01
  end

  # A hook of the scripts of unit `unit`.
  defp trigger_on(key, unit, hook, args) do
    for {{:creature, ^unit, _} = id, _} <- zone_state(key).scripts.instances,
        do: Instance.scripts(key, {:trigger, id, hook, args})
  end

  # The player boards a pile ("Enter The Pile!") and its "Search for Treasure" opens: the cast id
  # of its ServerSpellStart, for the client's answers.
  defp dive(key, guid, pile, search) do
    flush_spell_starts()
    Instance.activate_unit(key, guid, pile.entity.guid, :cast)
    target = pile.entity.guid

    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{server_unique_id: id, spell4_id: ^search, primary_target_id: ^target} -> id
        end
    after
      3_000 -> flunk("no ServerSpellStart of #{search} at pile #{target}")
    end
  end

  defp trigger(key, name, hook, args) do
    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == name))
    Instance.scripts(key, {:trigger, id, hook, args})
  end

  # -- the Protostar Hazard Training Course ------------------------------------------------

  # Plug 375 on plot 1; the player is thrown up onto the platform by the grav lift. `{key, guid, area}`.
  defp hazard_course(state, owner) do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "375"], state)

    ids = [@console, @lift, @center_caster, @side_caster]
    assert wait_until(fn -> Enum.all?(ids, &(units(key, &1) != [])) end, 5_000)
    %{1 => %{area: area, challenges: [@evasive]}} = HousingPlugs.challenge_plots(zone_state(key))
    {key, guid, area}
  end

  defp to_platform(key, guid, area) do
    [lift] = units(key, @lift)
    {lx, ly, lz} = position(lift)
    Instance.player_moved(key, guid, {lx + 0.5, ly, lz}, nil)
    {tx, ty, tz} = PlugChallenges.place(EvasiveManeuvers.landing(), area)

    assert wait_until(
             fn ->
               {x, y, z} = zone_state(key).entities[guid].position
               abs(x - tx) < 0.5 and abs(y - ty) < 0.5 and abs(z - tz) < 0.5
             end,
             3_000
           )
  end

  defp use_console(key, guid),
    do:
      trigger(key, "HazardTrainingConsole", :on_activate, [
        %{guid: guid},
        %{creature_id: @console},
        :activate
      ])

  # Run the sequence's step now (its timer firing): the first step of the timeline that matches.
  defp hazard_step(key, match) do
    i = Enum.find_index(EvasiveManeuvers.timeline(), fn {_at, step} -> match.(step) end)
    trigger(key, "HazardTrainingConsole", :on_timer, [{:step, i}, nil])
  end

  # On the platform at `offset` from the plot's centre, the sequence begun and its start run.
  defp in_training(key, guid, area, offset) do
    to_platform(key, guid, area)
    use_console(key, guid)
    Instance.player_moved(key, guid, PlugChallenges.place(offset, area), nil)
    assert wait_until(fn -> unlocked?(key, guid, @evasive) end, 3_000)
    hazard_step(key, &(&1 == :begin))
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @evasive)) end, 3_000)
  end

  defp hit_signal(key, guid, signal \\ 15_625),
    do:
      trigger(key, "HazardTrainingConsole", :on_signal, [
        :ravel,
        %{spell4_id: 45_626, signals: [{guid, signal}]}
      ])

  defp flush_chat do
    receive do
      {:"$gen_cast", {:send_packet, :server_chat, _}} -> flush_chat()
    after
      0 -> :ok
    end
  end

  test "the Hazard Training Course: the grav lift throws a player onto the platform, the console counts down and starts Evasive Maneuvers there",
       %{owner: owner, state: state} do
    {key, guid, area} = hazard_course(state, owner)

    # The console and the lift stand on the ground, which is not the challenge's area; the casters on the
    # platform, which is.
    for id <- [@console, @lift],
        [u] = units(key, id),
        do: refute(PlugChallenges.inside?(area, position(u)))

    assert length(units(key, @center_caster)) == 2 and length(units(key, @side_caster)) == 2

    for id <- [@center_caster, @side_caster],
        u <- units(key, id),
        do: assert(PlugChallenges.inside?(area, position(u)))

    to_platform(key, guid, area)
    assert PlugChallenges.inside?(area, zone_state(key).entities[guid].position)

    # The console's use: the countdown's first line at once, the start 15 s away; used again, nothing.
    flush_chat()
    use_console(key, guid)
    assert chat_sent?(1_000)
    %{run: %{t0: t0}} = script_state(key, "HazardTrainingConsole")
    use_console(key, guid)
    assert %{run: %{t0: ^t0}} = script_state(key, "HazardTrainingConsole")

    # The start: the player on the platform takes part.
    assert wait_until(fn -> unlocked?(key, guid, @evasive) end, 3_000)
    hazard_step(key, &(&1 == :begin))
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @evasive)) end, 3_000)
    assert %{run: %{players: %{^guid => 0}}} = script_state(key, "HazardTrainingConsole")
  end

  test "Evasive Maneuvers: a player under the platform at the start takes no part, and the sequence stops",
       %{owner: owner, state: state} do
    {key, guid, area} = hazard_course(state, owner)

    # On the ground by the console, under the platform's edge.
    [console] = units(key, @console)
    {cx, cy, cz} = position(console)
    Instance.player_moved(key, guid, {cx - 1.0, cy, cz}, nil)
    refute PlugChallenges.inside?(area, zone_state(key).entities[guid].position)
    use_console(key, guid)
    hazard_step(key, &(&1 == :begin))
    _ = Instance.info(key)

    assert running(key, guid, @evasive) == nil
    assert %{run: nil} = script_state(key, "HazardTrainingConsole")
  end

  test "Evasive Maneuvers: a turning cross hits where its arm comes round to, the 7th hit fails and the player is taken down",
       %{owner: owner, state: state} do
    {key, guid, area} = hazard_course(state, owner)
    pad = PlugChallenges.place(EvasiveManeuvers.pad(), area)

    # In the forward arm (Cross CCW's TelegraphDamage 4462) as the cross is cast, 6 m out; and where that arm
    # comes after three steps of its turn, in none of the four arms as it is cast.
    arms = BossKit.shapes([4462, 4463, 4464, 4465])
    turned = 3 * EvasiveManeuvers.cross_turn() * EvasiveManeuvers.cross_step_ms() / 1000
    ahead = BossKit.offset(pad, 0.0, 0, 6)
    spot = BossKit.offset(pad, turned, 0, 6)

    inside? = fn yaw ->
      Enum.any?(
        arms,
        &Telegraph.inside?(Telegraph.new(&1, pad, yaw, caster_is_player: false), spot, 1.0)
      )
    end

    assert Enum.any?(
             arms,
             &Telegraph.inside?(Telegraph.new(&1, pad, 0.0, caster_is_player: false), ahead, 1.0)
           )

    refute inside?.(0.0)
    assert inside?.(turned)

    in_training(key, guid, area, EvasiveManeuvers.pad())
    {ax, ay, az} = ahead
    Instance.player_moved(key, guid, {ax, ay - 0.2, az}, nil)

    hazard_step(key, &match?({:cross, 45_614, 1}, &1))

    # Its telegraph's phase, which holds no RavelSignal, counts nothing for a player in an arm.
    Process.sleep(1_000)
    assert running(key, guid, @evasive).count == 0

    # Its arms burn turning: one comes round to the spot that none covered as the cross was cast.
    {px, py, pz} = spot
    Instance.player_moved(key, guid, {px, py - 0.2, pz}, nil)
    assert wait_until(fn -> running(key, guid, @evasive).count >= 1 end, 4_500)

    # Another signal than the hazards' counts nothing; each hazard hit counts one and says so.
    count = running(key, guid, @evasive).count
    hit_signal(key, guid, 15_657)
    assert running(key, guid, @evasive).count == count

    flush_chat()
    for _ <- (count + 1)..6//1, do: hit_signal(key, guid)
    assert running(key, guid, @evasive).count == 6
    if count < 6, do: assert(chat_sent?(500))

    # The 7th fails the challenge; the player is taken down beside the console.
    hit_signal(key, guid)
    assert running(key, guid, @evasive) == nil

    refute match?(
             %{challenges: %{records: %{@evasive => %{completion_count: n}}}} when n >= 1,
             challenges(key, guid)
           )

    {gx, _, gz} = PlugChallenges.place(EvasiveManeuvers.ground(), area)

    assert wait_until(
             fn ->
               {x, _, z} = zone_state(key).entities[guid].position
               abs(x - gx) < 0.5 and abs(z - gz) < 0.5
             end,
             EvasiveManeuvers.down_ms() + 2_000
           )
  end

  test "Evasive Maneuvers: the gas hits who stands in it, and a run that lasts to the end completes",
       %{owner: owner, state: state} do
    {key, guid, area} = hazard_course(state, owner)
    in_training(key, guid, area, EvasiveManeuvers.pad())

    # The gas over the octagon: a hit each second for a player in it, none in an end square.
    hazard_step(key, &match?({:gas, :center, _}, &1))
    assert wait_until(fn -> running(key, guid, @evasive).count >= 1 end, 2_500)

    {sx, sy, sz} = PlugChallenges.place(EvasiveManeuvers.south_edge(), area)
    Instance.player_moved(key, guid, {sx, sy, sz + 7.0}, nil)
    Process.sleep(200)
    count = running(key, guid, @evasive).count
    Process.sleep(2 * EvasiveManeuvers.gas_tick_ms())
    assert running(key, guid, @evasive).count == count

    # The end: completed, and taken down beside the console.
    hazard_step(key, &(&1 == :complete))
    assert wait_until(fn -> running(key, guid, @evasive) == nil end, 2_000)

    assert match?(
             %{challenges: %{records: %{@evasive => %{completion_count: n}}}} when n >= 1,
             challenges(key, guid)
           )

    hazard_step(key, &(&1 == :down))
    {gx, _, gz} = PlugChallenges.place(EvasiveManeuvers.ground(), area)

    assert wait_until(
             fn ->
               {x, _, z} = zone_state(key).entities[guid].position
               abs(x - gx) < 0.5 and abs(z - gz) < 0.5
             end,
             2_000
           )
  end

  # -- the Spooky Graveyard, the Anti-Air Defense Tower and the Webbed Wood ---------------

  defp alive_units(key, ids),
    do: for(id <- List.wrap(ids), c <- units(key, id), c.entity.health > 0, do: c)

  defp guids(units), do: Enum.map(units, & &1.entity.guid)

  # Walk up to a unit and use it (its activate spell is cast, then the use).
  defp use_unit(key, guid, unit) do
    {x, y, z} = position(unit)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    Instance.activate_unit(key, guid, unit.entity.guid, :cast)
  end

  # The ServerSpellStart of `spell` at `target` within `timeout` ms: its cast id, or nil.
  defp spell_start(spell, target, timeout) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{server_unique_id: id, spell4_id: ^spell, primary_target_id: ^target} -> id
          _ -> spell_start(spell, target, timeout)
        end
    after
      timeout -> nil
    end
  end

  # A patch of dirt dug: its minigame ("Digging for artifacts", Spell4 45245) opens at it, and the
  # client says it passed. The dig is on the global cooldown: a player who digs again at once is
  # refused, and uses the patch again a moment later.
  defp dig(key, guid, patch) do
    {x, y, z} = position(patch)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)

    cast_id =
      Enum.find_value(1..6, fn _ ->
        flush_spell_starts()
        Instance.activate_unit(key, guid, patch.entity.guid, :cast)
        spell_start(45_245, patch.entity.guid, 500)
      end) || flunk("no ServerSpellStart of the dig at #{patch.entity.guid}")

    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)
  end

  defp spirits_out(key), do: alive_units(key, Map.keys(HeartAndSouls.spirits()))

  test "the Spooky Graveyard: the crypt starts Heart and Souls, a gravestone wakes a spirit, digs bring up its item, and its thanks count",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "348", "2"], state)

    ids = [HeartAndSouls.crypt() | HeartAndSouls.gravestones()]
    assert wait_until(fn -> Enum.all?(ids, &(length(units(key, &1)) == 1)) end, 5_000)
    %{1 => %{area: area, challenges: [@souls]}} = HousingPlugs.challenge_plots(zone_state(key))
    for id <- ids, [u] = units(key, id), do: assert(PlugChallenges.inside?(area, position(u)))

    # The crypt: the challenge starts, the Datachron says what to do, and the gravestones glow.
    [crypt] = units(key, HeartAndSouls.crypt())
    {cx, cy, cz} = position(crypt)
    Instance.player_moved(key, guid, {cx + 1.0, cy, cz}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @souls) end, 3_000)
    use_unit(key, guid, crypt)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @souls)) end, 5_000)
    assert wait_until(fn -> has_aura?(key, guid, HeartAndSouls.grave_tag()) end, 2_000)

    assert Enum.any?(
             Instance.scripts(key, :log),
             &match?(%{action: {:packet, ^guid, %{channel_type: 23}}}, &1)
           )

    # A gravestone: a spirit appears at it, and the patches of dirt lie out on the plot.
    [grave] = units(key, 46_503)
    use_unit(key, guid, grave)
    assert wait_until(fn -> length(spirits_out(key)) == 1 end, 5_000)
    [spirit] = spirits_out(key)
    {gx, _, gz} = position(grave)
    {sx, _, sz} = position(spirit)
    assert :math.sqrt((gx - sx) ** 2 + (gz - sz) ** 2) < 3.0
    assert wait_until(fn -> has_aura?(key, guid, HeartAndSouls.dirt_tag()) end, 2_000)
    refute has_aura?(key, guid, HeartAndSouls.grave_tag())

    patches = alive_units(key, HeartAndSouls.dirt())
    assert length(patches) == HeartAndSouls.dig_count()
    for p <- patches, do: assert(PlugChallenges.inside?(area, position(p)))

    # Another gravestone wakes no one while the spirit is out.
    trigger(key, "HeartAndSoulsGrave", :on_activate, [
      %{guid: guid},
      %{creature_id: 46_501},
      :activate
    ])

    Process.sleep(HeartAndSouls.rise_ms() + 400)
    assert length(spirits_out(key)) == 1

    # Digs until the spirit has its item back: a wrong one comes up and the count stays, or a
    # Lost Soul (at the player's level) to fight, or the right item.
    wants = HeartAndSouls.spirits()[spirit.entity.creature_id].wants

    ends =
      Enum.reduce_while(1..(HeartAndSouls.max_wrong() + 1), [], fn _, seen ->
        [patch | _] = alive_units(key, HeartAndSouls.dirt())
        items = guids(alive_units(key, HeartAndSouls.items()))
        dig(key, guid, patch)

        assert wait_until(
                 fn ->
                   running(key, guid, @souls).count == 1 or
                     alive_units(key, HeartAndSouls.lost_souls()) != [] or
                     guids(alive_units(key, HeartAndSouls.items())) -- items != []
                 end,
                 3_000
               )

        refute patch.entity.guid in guids(alive_units(key, HeartAndSouls.dirt()))

        new =
          for c <- alive_units(key, HeartAndSouls.items()),
              c.entity.guid not in items,
              do: c.entity.creature_id

        case {alive_units(key, HeartAndSouls.lost_souls()), new} do
          {[soul], _} ->
            assert soul.entity.level == 20
            assert running(key, guid, @souls).count == 0
            {:ok, :killed, _} = Instance.damage_creature(key, soul.entity.guid, guid, 100_000_000)
            {:halt, [:hostile | seen]}

          {[], [^wants]} ->
            {:halt, [:right | seen]}

          {[], [item]} ->
            assert item not in seen
            assert running(key, guid, @souls).count == 0
            {:cont, [item | seen]}
        end
      end)

    assert hd(ends) in [:right, :hostile]

    # The thanks: one, the digs counting nothing; the patches go, and the gravestones glow again.
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @souls)) end, 3_000)
    assert wait_until(fn -> alive_units(key, HeartAndSouls.dirt()) == [] end, 2_000)
    assert wait_until(fn -> has_aura?(key, guid, HeartAndSouls.grave_tag()) end, 2_000)
    refute has_aura?(key, guid, HeartAndSouls.dirt_tag())
    Process.sleep(300)
    assert running(key, guid, @souls).count == 1

    # The next spirit can be woken.
    use_unit(key, guid, grave)

    assert wait_until(
             fn -> Enum.any?(spirits_out(key), &(&1.entity.guid != spirit.entity.guid)) end,
             5_000
           )
  end

  # Two players who run it on one plot: the patches lie at the same eight places.
  test "Heart and Souls: a player's patches of dirt are theirs alone", %{
    owner: owner,
    state: state
  } do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "348", "2"], state)
    ids = [HeartAndSouls.crypt() | HeartAndSouls.gravestones()]
    assert wait_until(fn -> Enum.all?(ids, &(length(units(key, &1)) == 1)) end, 5_000)
    friend = joins(key, owner)

    for player <- [guid, friend] do
      [crypt] = units(key, HeartAndSouls.crypt())
      {x, y, z} = position(crypt)
      Instance.player_moved(key, player, {x + 1.0, y, z}, nil)
      assert wait_until(fn -> unlocked?(key, player, @souls) end, 3_000)
      use_unit(key, player, crypt)
      assert wait_until(fn -> has_aura?(key, player, HeartAndSouls.grave_tag()) end, 5_000)
    end

    [mine, theirs] =
      for player <- [guid, friend] do
        known = guids(alive_units(key, HeartAndSouls.dirt()))
        [grave] = units(key, 46_503)
        use_unit(key, player, grave)
        assert wait_until(fn -> has_aura?(key, player, HeartAndSouls.dirt_tag()) end, 5_000)
        for p <- alive_units(key, HeartAndSouls.dirt()), p.entity.guid not in known, do: p
      end

    assert length(mine) == HeartAndSouls.dig_count() and
             length(theirs) == HeartAndSouls.dig_count()

    shown? = &BezgelorProtocol.CreatureView.shown_to?(&1, &2)

    for {patches, whose, other} <- [{mine, guid, friend}, {theirs, friend, guid}], p <- patches do
      assert shown?.(p, whose)
      refute shown?.(p, other), "a patch of one player's is shown to the other"
    end

    # A dig of the owner's takes none of the friend's.
    [patch | _] = mine
    dig(key, guid, patch)

    assert wait_until(
             fn -> patch.entity.guid not in guids(alive_units(key, HeartAndSouls.dirt())) end,
             3_000
           )

    assert guids(theirs) -- guids(alive_units(key, HeartAndSouls.dirt())) == []
  end

  # A second player in the residence, at its owner's place: their unit.
  defp joins(key, owner) do
    {:ok, friend} =
      Characters.create_character(owner.account_id, %{
        realm_id: owner.realm_id,
        name: "Friend#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 20,
        world_id: @open,
        world_zone_id: 0
      })

    friend = Characters.get_character(friend.id)
    at = zone_state(key).entities[player(key)].position

    entity = %BezgelorCore.Entity{
      guid: BezgelorCore.EntityId.player(friend.id),
      type: :player,
      name: friend.name,
      level: friend.level,
      position: at,
      rotation: {0.0, 0.0, 0.0},
      health: 5_000,
      max_health: 5_000
    }

    connection = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter(key, entity, friend, connection)
    entity.guid
  end

  test "the Anti-Air Defense Tower: the pad takes a player up, a Rocket Launcher starts Steamglider Flurry, the gliders come and one shot down counts",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "2", "193"], state)

    assert wait_until(
             fn ->
               length(units(key, SteamgliderFlurry.launcher())) == 2 and
                 length(units(key, SteamgliderFlurry.teleporter())) == 1 and
                 length(units(key, SteamgliderFlurry.destination())) == 1
             end,
             5_000
           )

    %{2 => %{area: area, challenges: [@flurry]}} = HousingPlugs.challenge_plots(zone_state(key))

    # The pad: a player who stands on it is in the middle of the platform a second later.
    [pad] = units(key, SteamgliderFlurry.teleporter())
    [top] = units(key, SteamgliderFlurry.destination())
    {px, py, pz} = position(pad)
    Instance.player_moved(key, guid, {px + 0.5, py, pz}, nil)
    {tx, ty, tz} = position(top)

    assert wait_until(
             fn ->
               {x, y, z} = zone_state(key).entities[guid].position
               abs(x - tx) < 0.5 and abs(y - ty) < 0.5 and abs(z - tz) < 0.5
             end,
             3_000
           )

    # A Rocket Launcher: the challenge, the launcher, and the gliders on their circles.
    assert wait_until(fn -> unlocked?(key, guid, @flurry) end, 3_000)
    [launcher | _] = units(key, SteamgliderFlurry.launcher())
    use_unit(key, guid, launcher)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @flurry)) end, 5_000)
    assert wait_until(fn -> has_aura?(key, guid, SteamgliderFlurry.equipped()) end, 2_000)

    # The launcher's bar: the floating bar (slot 7) shows set 448, Target Painting.
    assert action_bar_shown(7, 2_000) == {7, 448, guid}

    n = length(SteamgliderFlurry.ivory_slots())
    assert wait_until(fn -> length(alive_units(key, SteamgliderFlurry.ivory())) == n end, 2_000)
    assert alive_units(key, SteamgliderFlurry.cerulean()) == []
    {ax, _, az} = PlugChallenges.place({0.79, 0.0, -0.35}, area)
    radii = for {r, _, _} <- SteamgliderFlurry.packs(), do: r

    for g <- alive_units(key, SteamgliderFlurry.ivory()) do
      {x, y, z} = position(g)
      r = :math.sqrt((x - ax) ** 2 + (z - az) ** 2)
      assert Enum.any?(radii, &(abs(&1 - r) < 0.05)), "#{r}"
      assert y > ty - 10.0
    end

    # One shot down counts, and another takes its place.
    # It gives no experience (ours: they come back in seconds), not at the player's own level either.
    xp = zone_state(key).player_info[guid].character.total_xp
    [glider | _] = alive_units(key, SteamgliderFlurry.ivory())
    assert %{spawn_def: %{experience: false}} = glider
    level = zone_state(key).player_info[guid].character.level
    Instance.update_creature(key, glider.entity.guid, &put_in(&1.entity.level, level))
    {:ok, :killed, _} = Instance.damage_creature(key, glider.entity.guid, guid, 100_000_000)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @flurry)) end, 2_000)
    assert zone_state(key).player_info[guid].character.total_xp == xp

    # The gliders shot down, by the script log. It keeps the zone's last 100 actions, a few seconds of them, so it is
    # read as they fall and not once at the end.
    shot_down = fn ->
      for %{action: {:challenge, ^guid, {:advance, 1}, @flurry}} = entry <-
            Instance.scripts(key, :log),
          do: entry
    end

    first = shot_down.()
    assert length(first) == 1

    assert wait_until(
             fn -> length(alive_units(key, SteamgliderFlurry.ivory())) == n end,
             SteamgliderFlurry.ivory_respawn_ms() + 2_000
           )

    # Target Painting, the launcher bar's button, aimed at a glider: its rockets hurt the gliders,
    # and the cast counts nothing by itself (only the gliders it shoots down).
    now = System.monotonic_time(:millisecond)
    me = zone_state(key).entities[guid].position
    {mx, _, mz} = me

    {gx, _, gz} =
      alive_units(key, SteamgliderFlurry.ivory())
      |> Enum.map(&BezgelorWorld.Zone.CreatureCombat.current_position(&1, now))
      |> Enum.min_by(fn {x, _, z} -> (x - mx) ** 2 + (z - mz) ** 2 end)

    Instance.player_moved(key, guid, me, {:math.atan2(-(gx - mx), -(gz - mz)), 0.0, 0.0})

    assert :cast ==
             Instance.bar_button(key, guid, %{
               set: 7,
               index: 0,
               target: 0,
               position: nil,
               client_cast_id: 7
             })

    assert wait_until(
             fn ->
               Enum.any?(
                 alive_units(key, SteamgliderFlurry.ivory()),
                 &(&1.entity.health < &1.entity.max_health)
               ) or running(key, guid, @flurry).count > 1
             end,
             5_000
           )

    shot =
      Enum.reduce(1..8, first, fn _, seen ->
        Process.sleep(500)
        Enum.uniq(seen ++ shot_down.())
      end)
      |> length()

    assert running(key, guid, @flurry).count == shot

    # The end of the run takes the launcher back.
    :ok = Instance.activity(key, {:challenge, guid, :advance, @flurry, 30 - shot})
    assert wait_until(fn -> running(key, guid, @flurry) == nil end, 2_000)
    assert wait_until(fn -> not has_aura?(key, guid, SteamgliderFlurry.equipped()) end, 2_000)
    # The slot goes back to the house's own bar (#3387).
    assert {7, 1553, ^guid} = action_bar_shown(7, 2_000)
  end

  # The next ServerShowActionBar for bar slot `slot` within `timeout` ms: `{slot, set, unit}`.
  defp action_bar_shown(slot, timeout) do
    receive do
      {:"$gen_cast", {:send_packet, :server_show_action_bar, bin}} ->
        r = BezgelorProtocol.PacketReader.new(bin)
        {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
        {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
        {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
        if set == slot, do: {set, id, unit}, else: action_bar_shown(slot, timeout)
    after
      timeout -> nil
    end
  end

  test "the Webbed Wood: Anachronondax comes at the player's level, a Spider Egg broken starts and counts Eggbeater, her death fails it",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "271", "2"], state)

    assert wait_until(fn -> length(units(key, Eggbeater.spawn_point())) == 1 end, 5_000)

    %{1 => %{area: area, challenges: [@eggbeater]}} =
      HousingPlugs.challenge_plots(zone_state(key))

    [point] = units(key, Eggbeater.spawn_point())
    assert PlugChallenges.inside?(area, position(point))

    # No one on the plot, no spider; a player on it, and she comes at their level.
    Process.sleep(Eggbeater.watch_ms() + 300)
    assert alive_units(key, Eggbeater.anachronondax()) == []
    {x, y, z} = position(point)
    Instance.player_moved(key, guid, {x, y, z + 6.0}, nil)
    assert wait_until(fn -> length(alive_units(key, Eggbeater.anachronondax())) == 1 end, 3_000)
    [spider] = alive_units(key, Eggbeater.anachronondax())
    assert spider.entity.level == 20

    # She lays eggs while she fights (her timer run at once here).
    {:ok, _, _} = Instance.damage_creature(key, spider.entity.guid, guid, 1)
    lay = fn -> trigger(key, "Anachronondax", :on_timer, [:lay, nil]) end

    egg_of = fn id ->
      Enum.find_value(1..40, fn _ ->
        lay.()
        List.first(alive_units(key, id))
      end)
    end

    egg = egg_of.(Eggbeater.spider_egg())
    assert egg != nil
    assert running(key, guid, @eggbeater) == nil

    # A Spider Egg broken starts the challenge and counts one.
    {:ok, :killed, _} = Instance.damage_creature(key, egg.entity.guid, guid, 100_000_000)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @eggbeater)) end, 2_000)

    # A Tainted one counts nothing: it gives the Brood or the entrails, whose pool snares a player
    # who walks into it.
    hatched =
      Enum.find_value(1..12, fn _ ->
        before = guids(alive_units(key, [Eggbeater.brood(), Eggbeater.entrails()]))
        tainted = egg_of.(Eggbeater.tainted_egg())
        {:ok, :killed, _} = Instance.damage_creature(key, tainted.entity.guid, guid, 100_000_000)

        assert wait_until(
                 fn ->
                   guids(alive_units(key, [Eggbeater.brood(), Eggbeater.entrails()])) -- before !=
                     []
                 end,
                 2_000
               )

        List.first(alive_units(key, Eggbeater.entrails()))
      end)

    assert running(key, guid, @eggbeater).count == 1
    assert %{entity: %{position: pool}} = hatched
    refute has_aura?(key, guid, Eggbeater.snare())
    Instance.player_moved(key, guid, pool, nil)
    assert wait_until(fn -> has_aura?(key, guid, Eggbeater.snare()) end, 2_000)

    # Her Venomous Mandible breaks the eggs before her, and those count for no one.
    eggs = [Eggbeater.spider_egg(), Eggbeater.tainted_egg()]
    before = guids(alive_units(key, eggs))
    lay.()
    [fresh] = guids(alive_units(key, eggs)) -- before
    trigger(key, "Anachronondax", :on_cast_completed, [Anachronondax.mandible(), []])
    assert wait_until(fn -> fresh not in guids(alive_units(key, eggs)) end, 2_000)
    Process.sleep(200)
    assert running(key, guid, @eggbeater).count == 1

    # Her death fails the run, and her eggs go with her.
    {:ok, :killed, _} = Instance.damage_creature(key, spider.entity.guid, guid, 100_000_000)
    assert wait_until(fn -> running(key, guid, @eggbeater) == nil end, 3_000)
    assert wait_until(fn -> alive_units(key, eggs) == [] end, 2_000)
  end

  # -- Shardspire Canyon, the Magma Flow and the Strain Maw --------------------------------

  test "Shardspire Canyon: light on the plot, the Plushie starts Top of the World, the Vind Plushie at the summit completes it",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    # (its rocks are drawn at facing 2 alone)
    {_reply, _state} = Commands.run(["plug", "1", "353", "2"], state)

    assert wait_until(
             fn ->
               length(units(key, TopOfTheWorld.plushie())) == 1 and
                 length(units(key, TopOfTheWorld.vind_plushie())) == 1
             end,
             5_000
           )

    %{1 => %{area: area, challenges: [@top]}} = HousingPlugs.challenge_plots(zone_state(key))
    [plushie] = units(key, TopOfTheWorld.plushie())
    [vind] = units(key, TopOfTheWorld.vind_plushie())
    {_, foot, _} = position(plushie)
    {_, summit, _} = position(vind)
    assert summit - foot > 150.0

    # On the plot, before any run: Altered Gravity.
    Instance.player_moved(key, guid, PlugChallenges.place({0.0, 0.0, 25.0}, area), nil)
    assert wait_until(fn -> has_aura?(key, guid, TopOfTheWorld.gravity()) end, 3_000)
    assert wait_until(fn -> unlocked?(key, guid, @top) end, 3_000)

    # The Vind Plushie does nothing before the start.
    use_unit(key, guid, vind)
    _ = Instance.info(key)
    assert running(key, guid, @top) == nil

    use_unit(key, guid, plushie)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @top)) end, 3_000)
    assert running(key, guid, @top).duration == 80_000

    # The Plushie again changes nothing; the Vind Plushie completes it.
    use_unit(key, guid, plushie)
    _ = Instance.info(key)
    assert match?(%{count: 0}, running(key, guid, @top))
    use_unit(key, guid, vind)
    assert wait_until(fn -> running(key, guid, @top) == nil end, 3_000)
    assert completed?(key, guid, @top)

    # Off the plot the gravity is the world's again.
    {x, y, z} = PlugChallenges.place({0.0, 0.0, 0.0}, area)
    Instance.player_moved(key, guid, {x + 200.0, y, z + 200.0}, nil)
    assert wait_until(fn -> not has_aura?(key, guid, TopOfTheWorld.gravity()) end, 3_000)
  end

  defp completed?(key, guid, id),
    do:
      match?(
        %{completion_count: n} when n > 0,
        get_in(challenges(key, guid), [Access.key(:challenges), Access.key(:records), id])
      )

  defp fires(key), do: alive_units(key, Map.keys(StompingGrounds.spots()))

  defp step_on(key, guid, fire) do
    {x, y, z} = position(fire)
    Instance.player_moved(key, guid, {x + 5.0, y, z}, nil)
    Instance.player_moved(key, guid, {x, y, z}, nil)
  end

  test "the Magma Flow: a fire stepped on goes out, starts and counts Stomping Grounds, and is lit again; Primal Blazes come from the second on",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "379"], state)
    assert wait_until(fn -> length(fires(key)) == 10 end, 5_000)

    %{1 => %{area: area, challenges: [@stomping]}} = HousingPlugs.challenge_plots(zone_state(key))
    [_elemental] = units(key, StompingGrounds.elemental())
    for f <- fires(key), do: assert(PlugChallenges.inside?(area, position(f)))

    Instance.player_moved(key, guid, PlugChallenges.place({0.0, 0.0, -28.0}, area), nil)
    assert wait_until(fn -> unlocked?(key, guid, @stomping) end, 3_000)
    assert running(key, guid, @stomping) == nil

    [first, second | _] = fires(key)
    step_on(key, guid, first)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @stomping)) end, 3_000)
    assert running(key, guid, @stomping).duration == 180_000
    assert wait_until(fn -> length(fires(key)) == 9 end, 2_000)

    # One fire brings no Primal Blaze, the second does, and it attacks.
    Process.sleep(2 * StompingGrounds.watch_ms())
    assert alive_units(key, StompingGrounds.blaze()) == []
    step_on(key, guid, second)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @stomping)) end, 3_000)
    assert wait_until(fn -> length(alive_units(key, StompingGrounds.blaze())) == 1 end, 3_000)
    [blaze] = alive_units(key, StompingGrounds.blaze())
    assert blaze.entity.level in StompingGrounds.blaze_levels()

    # Killed, it counts nothing.
    {:ok, :killed, _} = Instance.damage_creature(key, blaze.entity.guid, guid, 100_000_000)
    _ = Instance.info(key)
    assert match?(%{count: 2}, running(key, guid, @stomping))

    # The elemental lights them again.
    assert wait_until(
             fn -> length(fires(key)) == 10 end,
             StompingGrounds.out_ms() + 2 * StompingGrounds.light_ms() + 3_000
           )

    # The end of the run: no more Primal Blazes on the plot.
    :ok = Instance.activity(key, {:challenge, guid, :advance, @stomping, 23})
    assert wait_until(fn -> running(key, guid, @stomping) == nil end, 2_000)
    assert wait_until(fn -> alive_units(key, StompingGrounds.blaze()) == [] end, 3_000)
  end

  # Give 'Em the Boot started at its box on plot 2: `{key, guid, area, maw}`.
  defp boot(state, owner) do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "2", "515"], state)
    assert wait_until(fn -> length(units(key, GiveEmTheBoot.box())) == 1 end, 5_000)
    %{2 => %{area: area, challenges: [@boot]}} = HousingPlugs.challenge_plots(zone_state(key))
    [box] = units(key, GiveEmTheBoot.box())
    [maw] = units(key, GiveEmTheBoot.maw())
    {x, y, z} = position(box)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @boot) end, 3_000)
    use_unit(key, guid, box)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @boot)) end, 5_000)
    {key, guid, area, maw}
  end

  # Kick `jabbit`, put `at` metres from the maw's middle along +x, `toward` it or `:away` from it.
  # The jabbits wander the ring the kick is made in, and one that strays into its cone is kicked too
  # (swallowed as well, or killed if Slippery): the others are put across the pit first, so that the
  # kick hits `jabbit` alone.
  defp kick(key, guid, maw, jabbit, at, way) do
    {mx, _, mz} = position(maw)
    y = elem(position(jabbit), 1)
    spot = {mx + at, y, mz}
    side = if way == :toward, do: 4.0, else: -4.0
    {px, _, pz} = me = {mx + at + side, y, mz}
    # (yaw: forward is -sin, -cos)
    Instance.player_moved(key, guid, me, {:math.atan2(px - (mx + at), pz - mz), 0.0, 0.0})

    jabbits = [GiveEmTheBoot.slippery_jabbit() | GiveEmTheBoot.corrupted()]

    for %{entity: %{guid: other}} = c <- alive_units(key, jabbits), other != jabbit.entity.guid do
      :ok = place(key, other, {mx - 11.5, elem(position(c), 1), mz})
    end

    :ok = place(key, jabbit.entity.guid, spot)

    assert :cast ==
             Instance.bar_button(key, guid, %{
               set: 7,
               index: 0,
               target: 0,
               position: nil,
               client_cast_id: System.unique_integer([:positive])
             })
  end

  # A creature stands at `spot` from now on.
  defp place(key, unit, spot) do
    :sys.replace_state(
      GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))),
      fn state ->
        now = System.monotonic_time(:millisecond)

        %{
          state
          | zone_creatures:
              BezgelorWorld.Zone.Creatures.forced_move(state.zone_creatures, unit, spot, now)
        }
      end
    )

    :ok
  end

  test "the Strain Maw: the box gives the kick's bar and brings the jabbits, one kicked into the maw counts, one kicked elsewhere does not",
       %{owner: owner, state: state} do
    {key, guid, _area, maw} = boot(state, owner)
    assert running(key, guid, @boot).duration == 165_000
    assert wait_until(fn -> has_aura?(key, guid, GiveEmTheBoot.kicks()) end, 2_000)
    assert action_bar_shown(7, 2_000) == {7, 1532, guid}

    corrupted = fn -> alive_units(key, GiveEmTheBoot.corrupted()) end
    slippery = fn -> alive_units(key, GiveEmTheBoot.slippery_jabbit()) end
    assert wait_until(fn -> length(corrupted.()) == 4 end, 2_000)
    assert length(slippery.()) == GiveEmTheBoot.slippery()

    # Away from the maw: it flies the other way, and nothing counts.
    [one, two, three, four] = corrupted.()
    kick(key, guid, maw, one, 9.6, :away)
    Process.sleep(GiveEmTheBoot.land_ms() + 700)
    assert match?(%{count: 0}, running(key, guid, @boot))
    assert one.entity.guid in guids(corrupted.())

    # Toward it: the maw takes it, and it counts one. The kick itself counted nothing.
    kick(key, guid, maw, two, 11.5, :toward)

    assert wait_until(
             fn -> match?(%{count: 1}, running(key, guid, @boot)) end,
             GiveEmTheBoot.land_ms() + 3_000
           )

    assert wait_until(fn -> two.entity.guid not in guids(corrupted.()) end, 2_000)

    # The rest of the wave: then the four Lickers come.
    for {j, n} <- [{three, 2}, {four, 3}, {one, 4}] do
      Process.sleep(1_000)
      kick(key, guid, maw, j, 11.5, :toward)

      assert wait_until(
               fn -> match?(%{count: ^n}, running(key, guid, @boot)) end,
               GiveEmTheBoot.land_ms() + 3_000
             )
    end

    [_peeper, licker] = GiveEmTheBoot.corrupted()

    assert wait_until(
             fn -> length(alive_units(key, licker)) == 4 and length(corrupted.()) == 4 end,
             GiveEmTheBoot.pause_ms() + 4_000
           )

    # The end of the run takes the kicks, their bar and the jabbits.
    :ok = Instance.activity(key, {:challenge, guid, :advance, @boot, 16})
    assert wait_until(fn -> running(key, guid, @boot) == nil end, 2_000)
    assert wait_until(fn -> not has_aura?(key, guid, GiveEmTheBoot.kicks()) end, 2_000)
    assert wait_until(fn -> corrupted.() == [] and slippery.() == [] end, 2_000)
  end

  test "Give 'Em the Boot: a kick kills a Slippery Jabbit, and the run fails with the last of them",
       %{owner: owner, state: state} do
    {key, guid, _area, maw} = boot(state, owner)
    slippery = fn -> alive_units(key, GiveEmTheBoot.slippery_jabbit()) end
    assert wait_until(fn -> length(slippery.()) == GiveEmTheBoot.slippery() end, 2_000)
    [first | rest] = slippery.()

    kick(key, guid, maw, first, 11.5, :toward)
    assert wait_until(fn -> first.entity.guid not in guids(slippery.()) end, 2_000)
    assert match?(%{count: 0}, running(key, guid, @boot))

    # (the others fall to the same kick: the maw is told a kick hit them)
    trigger(key, "StrainMaw", :on_signal, [
      :kicked,
      %{player: guid, units: rest |> tl() |> guids()}
    ])

    Process.sleep(3 * GiveEmTheBoot.watch_ms())
    assert running(key, guid, @boot) != nil

    trigger(key, "StrainMaw", :on_signal, [
      :kicked,
      %{player: guid, units: guids([hd(rest)])}
    ])

    assert wait_until(fn -> running(key, guid, @boot) == nil end, 3_000)
    refute completed?(key, guid, @boot)
    assert wait_until(fn -> not has_aura?(key, guid, GiveEmTheBoot.kicks()) end, 2_000)
  end

  # -- the Osun Foundry and the Protostar Snowfield ------------------------------------------

  defp in_zone(key, fun),
    do: :sys.replace_state(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))), fun)

  # The run's clock goes on by `ms`.
  defp clock_on(key, guid, id, ms) do
    in_zone(key, fn state ->
      update_in(
        state,
        [
          :player_challenges,
          guid,
          :challenges,
          Access.key(:active),
          id,
          :deadline
        ],
        &(&1 - ms)
      )
    end)
  end

  defp aura(%{auras: auras}, spell), do: Enum.find(Map.values(auras), &(&1.spell4_id == spell))
  defp aura(_unit, _spell), do: nil

  defp press(key, guid, set, index, at \\ nil) do
    Instance.bar_button(key, guid, %{
      set: set,
      index: index,
      target: 0,
      position: at,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # Wait for `done?`, pressing again after 5 s, twice at most, as a player would: a hit can be deflected, and
  # on a busy machine a target walks out of a strike that lands late.
  defp again_until(done?, press, tries \\ 2) do
    done = Enum.any?(1..100, fn _ -> done?.() or (Process.sleep(50) && false) end)

    cond do
      done -> true
      tries == 0 -> false
      true -> press.() && again_until(done?, press, tries - 1)
    end
  end

  # Tower Defender started at its book on plot 1: `{key, guid, area, bar set}`.
  defp defender(state, owner) do
    {state, key} = at_home(state, owner)
    guid = player(key)
    # (its scenery is drawn at facing 2 alone)
    {_reply, _state} = Commands.run(["plug", "1", "220", "2"], state)
    assert wait_until(fn -> length(units(key, TowerDefender.book())) == 1 end, 5_000)
    %{1 => %{area: area, challenges: [@defender]}} = HousingPlugs.challenge_plots(zone_state(key))
    [book] = units(key, TowerDefender.book())
    assert units(key, TowerDefender.portal()) == []
    {x, y, z} = position(book)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @defender) end, 3_000)
    use_unit(key, guid, book)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @defender)) end, 5_000)
    assert wait_until(fn -> has_aura?(key, guid, TowerDefender.powers()) end, 2_000)

    # In the action bar's place (the VehicleBar, 0), as the recordings show; slot 1 is drawn for bots alone.
    assert {0 = set, 427, ^guid} = any_bar(427, 2_000)
    {key, guid, area, set}
  end

  # The action bar shown with ActionBarShortcutSet `id`: `{slot, id, unit}`.
  defp any_bar(id, timeout) do
    receive do
      {:"$gen_cast", {:send_packet, :server_show_action_bar, bin}} ->
        r = BezgelorProtocol.PacketReader.new(bin)
        {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
        {:ok, shown, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
        {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
        if shown == id, do: {set, shown, unit}, else: any_bar(id, timeout)
    after
      timeout -> nil
    end
  end

  test "the Osun Foundry: the book opens the portals and gives the powers; an Osun walks on while they hit it, slower in the frost, and its death gives nothing",
       %{owner: owner, state: state} do
    {key, guid, _area, set} = defender(state, owner)
    assert running(key, guid, @defender).duration == 255_000
    assert wait_until(fn -> length(units(key, TowerDefender.portal())) == 3 end, 2_000)

    [acolyte, _hammerlord, _warhound] = TowerDefender.osun()
    assert wait_until(fn -> length(alive_units(key, acolyte)) == 3 end, 13_000)
    xp = zone_state(key).player_info[guid].character.total_xp
    [first | _] = Enum.sort_by(alive_units(key, acolyte), & &1.entity.guid)
    unit = first.entity.guid
    now = fn -> Enum.find(units(key, acolyte), &(&1.entity.guid == unit)) end
    at = fn -> CreatureCombat.current_position(now.(), System.monotonic_time(:millisecond)) end

    pace = fn ms ->
      {a, t} = {at.(), System.monotonic_time(:millisecond)}
      Process.sleep(ms)

      BezgelorWorld.Script.Context.distance(a, at.()) /
        (System.monotonic_time(:millisecond) - t) * 1000
    end

    assert_in_delta pace.(1_000), TowerDefender.speed(acolyte), 0.4

    # A hit it deflects (a hit that lands is no fight either) doesn't turn it on the player.
    in_zone(key, fn state ->
      now = System.monotonic_time(:millisecond)
      update_in(state.zone_creatures, &BezgelorWorld.Zone.Creatures.enter_combat(&1, unit, guid, now))
    end)

    refute BezgelorCore.AI.in_combat?(now.().ai)

    # Orbital Strike: 6% of its health, and it walks on. (The zone's first ground cast may take seconds.)
    full = now.().entity.health
    assert press(key, guid, set, 0, at.()) == :cast
    assert again_until(
             fn -> now.().entity.health < full end,
             fn -> press(key, guid, set, 0, at.()) end
           )

    assert_in_delta (full - now.().entity.health) / full, 0.06, 0.035
    assert_in_delta pace.(1_000), TowerDefender.speed(acolyte), 0.4

    # A Frost Tower ahead of it: it goes at half its pace (CCStateAdditionalData 4) and is hurt
    # each second; another power pressed meanwhile leaves the tower where it is.
    {x, y, z} = at.()
    hurt = now.().entity.health
    assert press(key, guid, set, 1, {x, y, z + 1.5}) == :cast
    assert wait_until(fn -> length(units(key, 46_712)) == 1 end, 2_000)
    # The tower the player sees is that unit: an ordinary creature with a model, held where it was aimed.
    [tower] = units(key, 46_712)
    created = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(tower)
    assert %{entity_type: 0, display_info: 29_109, initial_commands: :explicit} = created
    assert wait_until(fn -> aura(now.(), 45_452) != nil end, 2_000)
    Process.sleep(300)
    # (over three of the tower's pulses: none of them stops it)
    assert_in_delta pace.(3_000), TowerDefender.speed(acolyte) / 2, 0.25
    assert press(key, guid, set, 0, at.()) == :cast
    Process.sleep(1_200)
    assert length(units(key, 46_712)) == 1
    assert now.() == nil or now.().entity.health < hurt * 0.85

    # The towers share a cooldown: a second one is refused.
    _ = press(key, guid, set, 2, {x, y, z})
    Process.sleep(200)
    assert units(key, 46_778) == []

    # Killed, it counts nothing and gives nothing.
    if now.(), do: Instance.damage_creature(key, unit, guid, 100_000_000)
    _ = Instance.info(key)
    assert match?(%{count: 0}, running(key, guid, @defender))
    assert zone_state(key).player_info[guid].character.total_xp == xp
  end

  test "the Osun Foundry: the waves count by the clock, and a run that holds completes and closes the portals",
       %{owner: owner, state: state} do
    {key, guid, _area, _set} = defender(state, owner)
    Process.sleep(2 * TowerDefender.watch_ms())
    assert match?(%{count: 0}, running(key, guid, @defender))

    clock_on(key, guid, @defender, 48_000)
    Process.sleep(2 * TowerDefender.watch_ms())
    assert match?(%{count: 0}, running(key, guid, @defender))
    clock_on(key, guid, @defender, 4_000)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @defender)) end, 2_000)
    clock_on(key, guid, @defender, 45_000)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @defender)) end, 2_000)
    clock_on(key, guid, @defender, 90_000)
    assert wait_until(fn -> match?(%{count: 4}, running(key, guid, @defender)) end, 2_000)

    clock_on(
      key,
      guid,
      @defender,
      running(key, guid, @defender).deadline - System.system_time(:millisecond) - 1_500
    )

    assert wait_until(fn -> running(key, guid, @defender) == nil end, 3_000)
    assert completed?(key, guid, @defender)
    assert wait_until(fn -> not has_aura?(key, guid, TowerDefender.powers()) end, 2_000)
    assert wait_until(fn -> units(key, TowerDefender.portal()) == [] end, 2_000)
    assert wait_until(fn -> alive_units(key, TowerDefender.osun()) == [] end, 2_000)
  end

  # An Osun at the end of its way: what is left of it is less than a metre.
  defp near_the_top(key, unit) do
    in_zone(key, fn state ->
      update_in(state, [Access.key(:scripts), Access.key(:instances)], fn instances ->
        Map.new(instances, fn
          {{:creature, ^unit, _} = k, %{state: %{portal: portal} = s} = i} ->
            way = TowerDefender.length_of(TowerDefender.way(portal))
            {k, %{i | state: %{s | done: way - 0.5}}}

          other ->
            other
        end)
      end)
    end)
  end

  test "the Osun Foundry: an Osun at the top is gone with a warning, and the fourth fails the run",
       %{owner: owner, state: state} do
    {key, guid, area, _set} = defender(state, owner)
    [acolyte | _] = TowerDefender.osun()
    assert wait_until(fn -> length(alive_units(key, acolyte)) == 3 end, 13_000)

    for unit <- guids(alive_units(key, acolyte)) do
      near_the_top(key, unit)
      assert wait_until(fn -> unit not in guids(units(key, acolyte)) end, 3_000)
      assert banner(430_284, 2_000)
    end

    # (three are let through)
    Process.sleep(2 * TowerDefender.watch_ms())
    assert running(key, guid, @defender) != nil

    data = %{unit: 0, plot: 1}
    assert area != nil
    trigger(key, "OsunFoundry", :on_signal, [:escaped, data])
    assert banner(430_030, 2_000)
    assert wait_until(fn -> running(key, guid, @defender) == nil end, 2_000)
    refute completed?(key, guid, @defender)
    assert wait_until(fn -> not has_aura?(key, guid, TowerDefender.powers()) end, 2_000)
    assert wait_until(fn -> units(key, TowerDefender.portal()) == [] end, 2_000)
  end

  # Was the Datachron's line of text `id`, said by the unit `unit_id`, sent within `timeout` ms?
  defp said(id, unit_id, timeout) do
    {:ok, text} = BezgelorData.get_text(id)
    line = %ServerChat{channel_type: 23, text: text, unit_id: unit_id}
    {:ok, w} = ServerChat.write(line, BezgelorProtocol.PacketWriter.new())
    want = BezgelorProtocol.PacketWriter.to_binary(w)

    receive do
      {:"$gen_cast", {:send_packet, :server_chat, ^want}} -> true
    after
      timeout -> false
    end
  end

  # Was the banner of text `id` sent within `timeout` ms?
  defp banner(id, timeout) do
    want =
      BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow.new(:urgent, id)
      |> then(fn packet ->
        {:ok, w} =
          BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow.write(
            packet,
            BezgelorProtocol.PacketWriter.new()
          )

        BezgelorProtocol.PacketWriter.to_binary(w)
      end)

    receive do
      {:"$gen_cast", {:send_packet, _opcode, ^want}} -> true
    after
      timeout -> false
    end
  end

  # Making It Snow started at its Translocator on plot 2: `{key, guid, area, bar set}`.
  defp snowfield(state, owner) do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "2", "529"], state)
    assert wait_until(fn -> length(units(key, MakingItSnow.translocator())) == 1 end, 5_000)
    %{2 => %{area: area, challenges: [@snow]}} = HousingPlugs.challenge_plots(zone_state(key))
    [translocator] = units(key, MakingItSnow.translocator())
    {x, y, z} = position(translocator)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @snow) end, 3_000)
    use_unit(key, guid, translocator)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @snow)) end, 5_000)
    assert wait_until(fn -> has_aura?(key, guid, MakingItSnow.device()) end, 2_000)
    assert {0 = set, 1592, ^guid} = any_bar(1592, 2_000)
    {key, guid, area, set}
  end

  # Was the player told within `timeout` ms that `unit` is in use, or free?
  defp in_use?(unit, in_use, timeout) do
    {:ok, w} =
      BezgelorProtocol.Packets.World.ServerUnitInUse.write(
        %BezgelorProtocol.Packets.World.ServerUnitInUse{unit_id: unit, in_use: in_use},
        BezgelorProtocol.PacketWriter.new()
      )

    want = BezgelorProtocol.PacketWriter.to_binary(w)

    receive do
      {:"$gen_cast", {:send_packet, :server_unit_in_use, ^want}} -> true
    after
      timeout -> false
    end
  end

  # The size `unit` is created in for a client that is sent it now.
  defp kept_size(key, unit), do: zone_state(key).zone_creatures.creatures[unit].spawn_def[:scale]

  # Was a client told to draw `unit` in another size? None of the packets that came is taken.
  defp size_sent?(unit) do
    {:messages, messages} = Process.info(self(), :messages)

    Enum.any?(
      messages,
      # (the unit, the time, two flags and the number of commands, then the first command's id, five bits: 22 is SetScale)
      fn
        {:"$gen_cast", {:send_packet, :server_entity_command, <<^unit::little-32, _time::32, rest::binary>>}} ->
          set_scale?(rest)

        _ ->
          false
      end
    )
  end

  defp set_scale?(data) do
    alias BezgelorProtocol.PacketReader
    {:ok, _, reader} = PacketReader.read_bits(PacketReader.new(data), 7)
    match?({:ok, 22, _}, PacketReader.read_bits(reader, 5))
  end

  # The player stands `back` metres north of `spot`, facing it (yaw: forward is -sin, -cos).
  defp face(key, guid, {x, y, z}, back),
    do: Instance.player_moved(key, guid, {x, y, z - back}, {:math.pi(), 0.0, 0.0})

  defp stacks(key, guid, spell) do
    ctx = %BezgelorWorld.Script.Context{
      z: zone_state(key),
      now: System.monotonic_time(:millisecond)
    }

    BezgelorWorld.Script.Context.stacks(ctx, guid, spell)
  end

  test "the Protostar Snowfield: piles vacuumed up are stored, blown at the ball one a second, and a full ball detonated counts and brings snow",
       %{owner: owner, state: state} do
    {key, guid, area, set} = snowfield(state, owner)
    assert running(key, guid, @snow).duration == 165_000
    piles = fn -> alive_units(key, MakingItSnow.pile()) end
    [ball] = units(key, MakingItSnow.ball())
    ball = ball.entity.guid
    [detonator] = units(key, MakingItSnow.detonator())
    assert length(piles.()) == length(MakingItSnow.piles())

    # Out of view of who runs it.
    [translocator] = units(key, MakingItSnow.translocator())
    ctx = fn -> %BezgelorWorld.Script.Context{z: zone_state(key)} end

    assert wait_until(
             fn ->
               BezgelorWorld.Script.Context.hidden_from?(ctx.(), guid, translocator.entity.guid)
             end,
             2_000
           )

    # The ball is small: the Detonator is in use, so its use is not offered.
    assert in_use?(detonator.entity.guid, true, 2_000)

    # Nothing stored: nothing to blow.
    ball_at = PlugChallenges.place(MakingItSnow.ball_spot(), area)
    face(key, guid, ball_at, 4.0)
    press(key, guid, set, 1)
    Process.sleep(1_500)
    assert stacks(key, ball, MakingItSnow.inflate()) == 0

    # The first heap: its three piles in four seconds, a stack each.
    [a, b, c | _] = MakingItSnow.piles()
    {hx, hy, hz} = PlugChallenges.place(a, area)
    {bx, _, _} = PlugChallenges.place(b, area)
    _ = c
    face(key, guid, {(hx + bx) / 2, hy, hz}, 4.0)
    [pile | _] = for u <- piles.(), {x, _, _} = position(u), abs(x - hx) < 0.1, do: u.entity.guid
    assert press(key, guid, set, 0) == :cast
    assert again_until(
             fn -> stacks(key, guid, MakingItSnow.storage()) == 3 end,
             fn -> press(key, guid, set, 0) end
           )

    assert length(piles.()) == length(MakingItSnow.piles()) - 3
    # Drawn smaller by the casts alone.
    refute size_sent?(pile)
    # What was left of them is gone: without what shrank it, it would lie there at its full size.
    assert wait_until(
             fn -> length(units(key, MakingItSnow.pile())) == length(MakingItSnow.piles()) - 3 end,
             1_000
           )

    # Blown at the ball: a stack a second, and it stops when they are gone.
    face(key, guid, ball_at, 4.0)
    assert press(key, guid, set, 1) == :cast
    assert wait_until(fn -> stacks(key, ball, MakingItSnow.inflate()) == 1 end, 3_000)
    assert stacks(key, guid, MakingItSnow.storage()) <= 2
    assert wait_until(fn -> stacks(key, ball, MakingItSnow.inflate()) == 3 end, 6_000)
    Process.sleep(2_500)
    assert stacks(key, ball, MakingItSnow.inflate()) == 3
    assert stacks(key, guid, MakingItSnow.storage()) == 0

    # Drawn larger by each breath, which stays a cast of its own: a size sent beside them would count twice. A client
    # that is sent the ball now gets it as large as that.
    snow = in_zone(key, & &1).zone_creatures.creatures[ball].auras
    assert snow |> Map.values() |> Enum.uniq_by(& &1.cast_id) |> length() == 3
    assert wait_until(fn -> kept_size(key, ball) == MakingItSnow.size(MakingItSnow.inflate(), 3) end, 2_000)
    assert_in_delta kept_size(key, ball), 2.374, 0.001
    refute size_sent?(ball)

    # Not full: the Detonator does nothing (its use takes half a second).
    use_unit(key, guid, detonator)
    Process.sleep(1_500)
    assert match?(%{count: 0}, running(key, guid, @snow))

    # Its snow gone (each breath a minute after it was blown): another ball lies there, small.
    in_zone(key, &put_in(&1.zone_creatures.creatures[ball].auras, %{}))

    assert wait_until(
             fn -> match?([b] when b != ball, guids(units(key, MakingItSnow.ball()))) end,
             2_000
           )

    [ball] = guids(units(key, MakingItSnow.ball()))
    assert stacks(key, ball, MakingItSnow.inflate()) == 0

    # The piles come back.
    assert wait_until(
             fn -> length(piles.()) == length(MakingItSnow.piles()) end,
             MakingItSnow.pile_ms() + 3_000
           )

    # Full with the tenth breath: it explodes, counts one, and more snow falls; another ball lies there, small again.
    [breath | _] = Map.values(snow)

    casts = fn unit, spell, count ->
      now = System.monotonic_time(:millisecond)

      auras =
        for n <- 1..count, reduce: %{} do
          auras ->
            aura = %{breath | spell4_id: spell, effect_unique_id: n, cast_id: n, stacks: 1}
            auras |> BezgelorWorld.Spell.Auras.add(aura, now) |> elem(0)
        end

      # (the new ball has carried none yet)
      in_zone(key, fn state ->
        update_in(state.zone_creatures.creatures[unit], &Map.put(&1, :auras, auras))
      end)
    end

    blow = &casts.(ball, MakingItSnow.inflate(), &1)
    blow.(MakingItSnow.full() - 1)
    assert stacks(key, ball, MakingItSnow.inflate()) == MakingItSnow.full() - 1
    refute in_use?(detonator.entity.guid, false, 2 * MakingItSnow.watch_ms())
    blow.(MakingItSnow.full())
    assert stacks(key, ball, MakingItSnow.inflate()) == MakingItSnow.full()
    assert units(key, MakingItSnow.snowfall()) == []
    assert in_use?(detonator.entity.guid, false, 2_000)
    use_unit(key, guid, detonator)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @snow)) end, 3_000)
    assert in_use?(detonator.entity.guid, true, 2_000)
    # (a second use on the same ball counts nothing)
    use_unit(key, guid, detonator)
    assert wait_until(fn -> length(units(key, MakingItSnow.snowfall())) == 1 end, 3_000)
    assert match?(%{count: 1}, running(key, guid, @snow))

    assert wait_until(
             fn ->
               match?([_], units(key, MakingItSnow.ball())) and
                 ball not in guids(units(key, MakingItSnow.ball()))
             end,
             MakingItSnow.ball_ms() + 3_000
           )

    # The next ball takes the snow blown at it, and the snow that fell on the same spot takes none (GitHub #4480).
    [next] = guids(units(key, MakingItSnow.ball()))
    [fallen] = guids(units(key, MakingItSnow.snowfall()))
    face(key, guid, {(hx + bx) / 2, hy, hz}, 4.0)
    press(key, guid, set, 0)

    assert again_until(
             fn -> stacks(key, guid, MakingItSnow.storage()) >= 1 end,
             fn -> press(key, guid, set, 0) end
           )

    face(key, guid, ball_at, 4.0)
    press(key, guid, set, 1)

    assert again_until(
             fn -> stacks(key, next, MakingItSnow.inflate()) >= 1 end,
             fn -> press(key, guid, set, 1) end
           )

    assert stacks(key, fallen, MakingItSnow.inflate()) == 0

    # A pile half vacuumed up is as small for a client that is sent it now.
    [half | _] = guids(piles.())
    casts.(half, MakingItSnow.vacuumed(), 2)
    assert wait_until(fn -> kept_size(key, half) == MakingItSnow.size(MakingItSnow.vacuumed(), 2) end, 2_000)
    assert_in_delta kept_size(key, half), 0.445, 0.001

    # The end of the run takes the device, and the Translocator is back.
    :ok = Instance.activity(key, {:challenge, guid, :advance, @snow, 2})
    assert wait_until(fn -> running(key, guid, @snow) == nil end, 2_000)
    assert wait_until(fn -> not has_aura?(key, guid, MakingItSnow.device()) end, 2_000)

    assert wait_until(
             fn ->
               not BezgelorWorld.Script.Context.hidden_from?(
                 ctx.(),
                 guid,
                 translocator.entity.guid
               )
             end,
             2_000
           )
  end

  # -- the Blasted Landscape and the Trench Battlefield ------------------------------------

  # The states of the scripts of unit `unit` go through `fun`.
  defp script_states(key, unit, fun) do
    in_zone(key, fn state ->
      update_in(state, [Access.key(:scripts), Access.key(:instances)], fn instances ->
        Map.new(instances, fn
          {{:creature, ^unit, _} = k, %{state: %{} = s} = i} -> {k, %{i | state: fun.(s)}}
          other -> other
        end)
      end)
    end)
  end

  defp kill(key, guid, unit),
    do: assert({:ok, :killed, _} = Instance.damage_creature(key, unit, guid, 100_000_000))

  test "the Blasted Landscape: the player's own beacon starts the onslaught, a wave counts when all of it is dead, the sixth is a robot of the player's faction",
       %{owner: owner, state: state} do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "313", "2"], state)
    [mine, other] = BlastedLandscape.beacons()
    assert BlastedLandscape.faction(mine) == owner.faction_id
    assert wait_until(fn -> length(units(key, mine) ++ units(key, other)) == 2 end, 5_000)
    %{1 => %{area: area, challenges: ids}} = HousingPlugs.challenge_plots(zone_state(key))
    assert Enum.sort(ids) == [985, @onslaught]
    [beacon] = units(key, mine)
    [theirs] = units(key, other)
    {x, y, z} = position(beacon)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @onslaught) end, 3_000)
    assert wait_until(fn -> hidden?(key, guid, theirs) end, 2_000)
    refute hidden?(key, guid, beacon)

    # The other faction's beacon does nothing for this player.
    trigger(key, "BlastedLandscapeBeacon", :on_activate, [
      %{guid: guid, faction: 167},
      beacon.entity,
      :activate
    ])

    Process.sleep(200)
    assert challenges(key, guid).challenges.active == %{}

    use_unit(key, guid, beacon)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @onslaught)) end, 5_000)
    assert running(key, guid, @onslaught).duration == 240_000
    foes = BlastedLandscape.invaders(mine)

    # Nobody for 8 s, then the first two, which attack.
    Process.sleep(BlastedLandscape.pause_ms() - 2_000)
    assert alive_units(key, foes) == []

    for {wave, i} <- Enum.with_index(BlastedLandscape.waves(mine)) do
      if i > 0 do
        Process.sleep(2 * BlastedLandscape.watch_ms())
        assert alive_units(key, foes) == []
        # (the pause is over)
        script_states(key, beacon.entity.guid, &%{&1 | at: System.monotonic_time(:millisecond)})
      end

      assert wait_until(fn -> length(alive_units(key, foes)) == length(wave) end, 4_000)
      out = alive_units(key, foes)
      assert out |> Enum.map(& &1.entity.creature_id) |> Enum.sort() == Enum.sort(wave)

      for %{entity: e} = c <- out do
        assert e.level == BlastedLandscape.level()
        assert PlugChallenges.inside?(area, position(c))
      end

      if i == 0 do
        assert wait_until(
                 fn -> Enum.any?(alive_units(key, foes), &(&1.ai.state == :combat)) end,
                 5_000
               )

        # One dead is no wave.
        kill(key, guid, hd(out).entity.guid)
        Process.sleep(3 * BlastedLandscape.watch_ms())
        assert match?(%{count: 0}, running(key, guid, @onslaught))
      end

      for unit <- guids(alive_units(key, foes)), do: kill(key, guid, unit)

      if i < 5,
        do:
          assert(
            wait_until(
              fn -> match?(%{count: n} when n == i + 1, running(key, guid, @onslaught)) end,
              2_000
            )
          )
    end

    assert wait_until(fn -> running(key, guid, @onslaught) == nil end, 2_000)
    assert completed?(key, guid, @onslaught)
    assert wait_until(fn -> script_state(key, "BlastedLandscapeBeacon") == nil end, 2_000)
  end

  test "Blasted Landscape Onslaught!: the invaders are gone when the run ends", %{
    owner: owner,
    state: state
  } do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "313", "2"], state)
    [mine, _] = BlastedLandscape.beacons()
    assert wait_until(fn -> length(units(key, mine)) == 1 end, 5_000)
    [beacon] = units(key, mine)
    {x, y, z} = position(beacon)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @onslaught) end, 3_000)
    use_unit(key, guid, beacon)
    assert wait_until(fn -> running(key, guid, @onslaught) != nil end, 5_000)
    foes = BlastedLandscape.invaders(mine)
    assert wait_until(fn -> length(alive_units(key, foes)) == 2 end, 11_000)

    clock_on(key, guid, @onslaught, 240_000)
    assert wait_until(fn -> running(key, guid, @onslaught) == nil end, 3_000)
    refute completed?(key, guid, @onslaught)
    assert wait_until(fn -> alive_units(key, foes) == [] end, 2_000)
  end

  test "Blasted Landscape Onslaught!: a player off the plot for a moment comes back to the same wave", %{
    owner: owner,
    state: state
  } do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "313", "2"], state)
    [mine, _] = BlastedLandscape.beacons()
    assert wait_until(fn -> length(units(key, mine)) == 1 end, 5_000)
    %{1 => %{area: area}} = HousingPlugs.challenge_plots(zone_state(key))
    [beacon] = units(key, mine)
    {x, y, z} = position(beacon)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @onslaught) end, 3_000)
    use_unit(key, guid, beacon)
    assert wait_until(fn -> script_state(key, "BlastedLandscapeBeacon") != nil end, 5_000)
    script_states(key, beacon.entity.guid, &%{&1 | beaten: 4, at: System.monotonic_time(:millisecond)})
    foes = BlastedLandscape.invaders(mine)
    assert wait_until(fn -> length(alive_units(key, foes)) == 3 end, 4_000)
    wave = Enum.sort(guids(alive_units(key, foes)))

    # Off the plot, within the 10 s the challenge gives to come back.
    Instance.player_moved(key, guid, {area.x_max + 6.0, y, z}, nil)
    Process.sleep(4 * BlastedLandscape.watch_ms())
    assert running(key, guid, @onslaught) != nil
    assert Enum.sort(guids(alive_units(key, foes))) == wave
    assert script_state(key, "BlastedLandscapeBeacon").beaten == 4
  end

  @control 42_357

  # Trench Battlefield started at its Start Control on plot 1: `{key, guid, area, the control's unit}`.
  defp trench(state, owner) do
    {state, key} = at_home(state, owner)
    guid = player(key)
    {_reply, _state} = Commands.run(["plug", "1", "365"], state)
    assert wait_until(fn -> length(units(key, @control)) == 1 end, 5_000)
    %{1 => %{area: area, challenges: [@trench]}} = HousingPlugs.challenge_plots(zone_state(key))
    [control] = units(key, @control)
    {x, y, z} = position(control)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @trench) end, 3_000)
    use_unit(key, guid, control)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @trench)) end, 5_000)
    assert banner(TrenchBattlefield.text(:start), 2_000)
    assert wait_until(fn -> script_state(key, "TrenchControl") != nil end, 2_000)
    {key, guid, area, control.entity.guid}
  end

  defp trench_foes(key), do: alive_units(key, TrenchBattlefield.invaders(@control))

  # The next invader is on its way: its unit. (Those that walk already stay.)
  defp next_invader(key, control) do
    before = guids(trench_foes(key))
    assert wait_until(fn -> script_state(key, "TrenchControl") != nil end, 2_000)
    script_states(key, control, &%{&1 | next: System.monotonic_time(:millisecond)})
    assert wait_until(fn -> guids(trench_foes(key)) -- before != [] end, 2_000)
    [unit] = guids(trench_foes(key)) -- before
    unit
  end

  # An invader stands at the end of the part of its way it is on.
  defp at_the_end(key, unit) do
    test = self()

    script_states(key, unit, fn s ->
      send(test, {:last, List.last(s.left)})
      %{s | left: [List.last(s.left)]}
    end)

    assert_receive {:last, spot}
    place(key, unit, spot)
  end

  defp foe(key, unit),
    do: Enum.find(units_of(key), &(&1.entity.guid == unit))

  defp units_of(key), do: BezgelorWorld.Zone.Creatures.list(zone_state(key).zone_creatures)

  # A turret of the plot, used.
  defp raise_turret(key, guid, area, n) do
    at = PlugChallenges.place(TrenchBattlefield.turrets(@control)[n], area)

    turret =
      Enum.find(
        units(key, TrenchBattlefield.turret(@control)),
        &(BezgelorWorld.Script.Context.distance(position(&1), at) < 0.5)
      )

    use_unit(key, guid, turret)
    assert wait_until(fn -> n in script_state(key, "TrenchControl").up end, 5_000)
    turret.entity.guid
  end

  # What shoots at the muzzle of turret `n`.
  defp muzzle(key, area, n) do
    at = PlugChallenges.place(elem(TrenchBattlefield.muzzles(@control)[n], 0), area)

    key
    |> units(TrenchBattlefield.muzzle())
    |> Enum.find(&(BezgelorWorld.Script.Context.distance(position(&1), at) < 0.1))
  end

  # The next cast of `spell4_id` by `caster` within 6 s: its Go's entry for `target` (or one of them), or nil.
  defp shot(caster, spell4_id, target, until \\ System.monotonic_time(:millisecond) + 6_000) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        case SpellPacketDecode.start(bin) do
          %{spell4_id: ^spell4_id, caster_id: ^caster, server_unique_id: id} ->
            # (a turret's shot has a cast of 1 s)
            go_entry(id, target, 3_000)

          _ ->
            shot(caster, spell4_id, target, until)
        end
    after
      max(until - System.monotonic_time(:millisecond), 0) -> nil
    end
  end

  test "the Trench Battlefield: the Start Control starts it; an invader walks on without a fight, and its death counts one and gives no experience to a weak player",
       %{owner: owner, state: state} do
    {key, guid, area, control} = trench(state, owner)
    assert running(key, guid, @trench).duration == 300_000
    assert length(units(key, TrenchBattlefield.turret(@control))) == 3

    unit = next_invader(key, control)
    yeti = foe(key, unit)
    assert yeti.entity.creature_id == TrenchBattlefield.yeti(@control)
    # (the player is level 20)
    assert yeti.entity.level == 41
    now = fn -> System.monotonic_time(:millisecond) end
    at = fn -> CreatureCombat.current_position(foe(key, unit), now.()) end
    assert PlugChallenges.inside?(area, at.())

    # Its way leads south, at its walking pace, and nobody near it makes it fight.
    {x, y, z} = from = at.()
    Instance.player_moved(key, guid, {x + 2.0, y, z}, nil)
    Process.sleep(3_000)
    walked = BezgelorWorld.Script.Context.distance(from, at.())
    assert_in_delta walked / 3, TrenchInvader.speed(), 0.5
    assert elem(at.(), 2) > z
    refute BezgelorCore.AI.in_combat?(foe(key, unit).ai)

    xp = zone_state(key).player_info[guid].character.total_xp
    kill(key, guid, unit)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @trench)) end, 2_000)
    Process.sleep(300)
    assert match?(%{count: 1}, running(key, guid, @trench))
    assert zone_state(key).player_info[guid].character.total_xp == xp
  end

  test "the Trench Battlefield: a yeti a player hits fights them, and sets out again when the fight is over",
       %{owner: owner, state: state} do
    {key, guid, _area, control} = trench(state, owner)
    unit = next_invader(key, control)
    {x, y, z} = position(foe(key, unit))
    Instance.player_moved(key, guid, {x + 3.0, y, z}, nil)
    {:ok, _, _} = Instance.damage_creature(key, unit, guid, 10)

    assert wait_until(
             fn ->
               match?(%{ai: %{state: :combat, target_guid: ^guid}}, foe(key, unit))
             end,
             2_000
           )

    # (a fight of some looks at its way)
    Process.sleep(3 * TrenchInvader.watch_ms())
    refute match?(%{walking?: true}, unit_state(key, unit))

    # The player is gone from the fight: it goes back and sets out again.
    in_zone(key, fn state ->
      update_in(state.zone_creatures.creatures[unit].ai, &BezgelorCore.AI.start_evade(&1))
    end)

    assert wait_until(
             fn -> match?(%{leg: :turret, walking?: true}, unit_state(key, unit)) end,
             8_000
           )

    refute BezgelorCore.AI.in_combat?(foe(key, unit).ai)
  end

  test "the Trench Battlefield: an active turret shoots the invaders, and its kill counts; a yeti that reaches it knocks it out",
       %{owner: owner, state: state} do
    {key, guid, area, control} = trench(state, owner)
    [one, _, _] = for n <- 1..3, do: raise_turret(key, guid, area, n)
    two = muzzle(key, area, 2).entity.guid
    assert banner(TrenchBattlefield.text(:turrets_up), 2_000)

    # An active one offers its use no more.
    assert in_use?(one, true, 1_000)

    # (a yeti for turret 1)
    script_states(key, control, &%{&1 | sent: 3})
    unit = next_invader(key, control)
    at_the_end(key, unit)

    # It strikes the turret, which holds until the last blow.
    assert shot(unit, TrenchInvader.maul(), one) != nil
    assert 1 in script_state(key, "TrenchControl").up
    assert %{leg: :smash} = unit_state(key, unit)

    assert wait_until(
             fn -> 1 not in script_state(key, "TrenchControl").up end,
             TrenchBattlefield.smashes() * TrenchBattlefield.smash_ms() + 2_000
           )

    assert Enum.sort(script_state(key, "TrenchControl").up) == [2, 3]
    assert in_use?(one, false, 1_000)
    assert wait_until(fn -> match?(%{leg: :trench}, unit_state(key, unit)) end, 2_000)

    # The other two shoot it as it goes on, and it fights nobody.
    full = foe(key, unit).entity.max_health
    assert wait_until(fn -> foe(key, unit).entity.health < full end, 8_000)
    assert_in_delta rem(full - foe(key, unit).entity.health, round(full * 0.06)) / full, 0.0, 0.01
    refute BezgelorCore.AI.in_combat?(foe(key, unit).ai)

    # A shot names its target, the invader nearest to the gun, or the client would draw no beam to it.
    # (the test's player was put on the plot, so its client was not shown the gun: AGENTS.md, "Moving a player")
    BezgelorWorld.CreatureViewers.add(two, self())
    foes = guids(trench_foes(key))
    assert shot(two, 42_807, foes) != nil

    # And as it goes off, the muzzle flash.
    assert shot(two, TrenchBattlefield.flash(), foes) != nil

    count = running(key, guid, @trench).count

    for foe <- guids(trench_foes(key)),
        do: in_zone(key, &put_in(&1.zone_creatures.creatures[foe].entity.health, 1))

    assert wait_until(
             fn -> match?(%{count: n} when n > count, running(key, guid, @trench)) end,
             8_000
           )

    # All down.
    for n <- [2, 3],
        do:
          trigger(key, "TrenchControl", :on_signal, [
            :blown_up,
            %{unit: 0, turret: n, plot: 1, mammodin?: true}
          ])

    assert script_state(key, "TrenchControl").up == []
    assert banner(TrenchBattlefield.text(:turrets_down), 2_000)
  end

  test "the Trench Battlefield: a yeti drawn off the turret it strikes leaves it up", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, control} = trench(state, owner)
    turret = raise_turret(key, guid, area, 1)
    script_states(key, control, &%{&1 | sent: 3})
    unit = next_invader(key, control)
    at_the_end(key, unit)
    assert shot(unit, TrenchInvader.maul(), turret) != nil
    {x, y, z} = position(foe(key, unit))
    Instance.player_moved(key, guid, {x + 2.0, y, z}, nil)
    {:ok, _, _} = Instance.damage_creature(key, unit, guid, 10)

    assert wait_until(
             fn -> match?(%{ai: %{state: :combat, target_guid: ^guid}}, foe(key, unit)) end,
             2_000
           )

    Process.sleep(TrenchBattlefield.smashes() * TrenchBattlefield.smash_ms())
    assert 1 in script_state(key, "TrenchControl").up
  end

  test "the Trench Battlefield: a mammodin blows up beside an active turret, and does not pass", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, control} = trench(state, owner)
    raise_turret(key, guid, area, 3)
    script_states(key, control, &%{&1 | sent: 2})
    unit = next_invader(key, control)
    assert foe(key, unit).entity.creature_id == TrenchBattlefield.mammodin()
    {:ok, _, _} = Instance.damage_creature(key, unit, guid, 10)
    refute BezgelorCore.AI.in_combat?(foe(key, unit).ai)

    at_the_end(key, unit)
    assert wait_until(fn -> match?(%{leg: :asked}, unit_state(key, unit)) end, 2_000)
    assert 3 in script_state(key, "TrenchControl").up

    assert wait_until(
             fn -> script_state(key, "TrenchControl").up == [] end,
             TrenchInvader.detonation_ms() + 2_000
           )

    assert wait_until(fn -> unit not in guids(trench_foes(key)) end, 2_000)
    assert script_state(key, "TrenchControl").passed == 0
    assert match?(%{count: 0}, running(key, guid, @trench))
  end

  test "the Trench Battlefield: an invader through leaves, the third warns and the fifth fails the run",
       %{owner: owner, state: state} do
    {key, guid, area, control} = trench(state, owner)
    turret = raise_turret(key, guid, area, 3)
    unit = next_invader(key, control)
    at_the_end(key, unit)
    assert wait_until(fn -> match?(%{leg: :trench}, unit_state(key, unit)) end, 2_000)
    assert script_state(key, "TrenchControl").passed == 0
    at_the_end(key, unit)
    assert wait_until(fn -> script_state(key, "TrenchControl").passed == 1 end, 2_000)
    assert wait_until(fn -> unit not in guids(trench_foes(key)) end, 4_000)
    assert match?(%{count: 0}, running(key, guid, @trench))

    pass = fn plot ->
      trigger(key, "TrenchControl", :on_signal, [
        :passed,
        %{unit: 0, turret: 1, plot: plot, mammodin?: false}
      ])
    end

    # (another plot's invader is none of this one's)
    pass.(6)
    assert script_state(key, "TrenchControl").passed == 1
    pass.(1)
    refute banner(TrenchBattlefield.text(:nearly_overrun), 300)
    pass.(1)
    assert banner(TrenchBattlefield.text(:nearly_overrun), 2_000)
    pass.(1)
    assert running(key, guid, @trench) != nil
    last = next_invader(key, control)
    pass.(1)
    assert banner(TrenchBattlefield.text(:overrun), 2_000)
    assert wait_until(fn -> running(key, guid, @trench) == nil end, 2_000)
    refute completed?(key, guid, @trench)
    assert wait_until(fn -> last not in guids(trench_foes(key)) end, 2_000)
    # The turret is down again, and free to use.
    assert in_use?(turret, false, 1_000)
  end

  test "the Trench Battlefield: stepping off the plot for a moment forgets no invader through and no turret", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, control} = trench(state, owner)
    raise_turret(key, guid, area, 3)
    script_states(key, control, &%{&1 | passed: 4})
    {_, y, z} = zone_state(key).entities[guid].position

    # Off the plot, within the 10 s the challenge gives to come back.
    Instance.player_moved(key, guid, {area.x_max + 6.0, y, z}, nil)
    Process.sleep(4 * TrenchBattlefield.watch_ms())
    assert running(key, guid, @trench) != nil
    assert %{passed: 4, up: [3]} = script_state(key, "TrenchControl")
  end

  test "the Trench Battlefield: an explosive disarmed is no invader through, one left to blow is", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, control} = trench(state, owner)
    c4 = fn -> units(key, TrenchBattlefield.explosive(@control)) end
    due = fn -> script_states(key, control, &%{&1 | explosive: System.monotonic_time(:millisecond)}) end
    assert wait_until(fn -> script_state(key, "TrenchControl") != nil end, 2_000)
    assert c4.() == []

    due.()
    assert wait_until(fn -> length(c4.()) == 1 end, 2_000)
    assert banner(TrenchBattlefield.text(:explosive_placed), 2_000)
    [explosive] = c4.()
    assert PlugChallenges.inside?(area, position(explosive))

    # Its use is the client's rapid-tap window (ClientSideInteraction 856): lost, nothing happens.
    for {answer, left} <- [{0, 1}, {1, 0}] do
      use_unit(key, guid, explosive)
      cast_id = spell_start(45_242, explosive.entity.guid, 2_000)
      assert is_integer(cast_id)
      Instance.client_side_interaction(key, guid, cast_id, 3)
      Instance.client_side_interaction(key, guid, cast_id, answer)
      if left == 1, do: refute(banner(TrenchBattlefield.text(:explosive_disarmed), 1_000))
    end

    assert banner(TrenchBattlefield.text(:explosive_disarmed), 5_000)
    assert wait_until(fn -> c4.() == [] end, 2_000)
    assert match?(%{passed: 0, fuse: nil}, script_state(key, "TrenchControl"))

    # The next one is at the other place; nobody disarms it.
    due.()
    assert wait_until(fn -> length(c4.()) == 1 end, 2_000)
    [other] = c4.()

    assert BezgelorWorld.Script.Context.distance(position(other), position(explosive)) > 5.0
    script_states(key, control, &%{&1 | fuse: System.monotonic_time(:millisecond)})
    assert wait_until(fn -> c4.() == [] end, 2_000)
    assert match?(%{passed: 1, fuse: nil}, script_state(key, "TrenchControl"))
  end

  # -- the Boxing Gym, the Shade's Pyre, Ice-Shaper's Lair and the Zombie Playground ----------

  # Plug `plug` on plot `plot`, whose units are `ids`: `{key, guid, area}`, the player at the residence's entrance.
  defp plug_up(state, owner, plot, plug, ids) do
    {state, key} = at_home(state, owner)
    {_reply, _state} = Commands.run(["plug", "#{plot}", "#{plug}"], state)
    assert wait_until(fn -> Enum.all?(ids, &(units(key, &1) != [])) end, 5_000)
    {key, player(key), HousingPlugs.challenge_plots(zone_state(key))[plot].area}
  end

  defp stand(key, guid, area, offset),
    do: Instance.player_moved(key, guid, PlugChallenges.place(offset, area), nil)

  defp player_unit(key, guid), do: zone_state(key).entities[guid]

  # Is line `text` shown in the communicator within `timeout` ms?
  defp head_says?(text, timeout) do
    receive do
      {:"$gen_cast", {:send_packet, :server_story_text_communicator, <<^text::little-32, _::binary>>}} -> true
    after
      timeout -> false
    end
  end

  # Super Brawl! started at P.A.P.P.I. on plot 1: `{key, guid, area, P.A.P.P.I.'s unit}`.
  defp gym(state, owner) do
    {key, guid, area} = plug_up(state, owner, 1, 521, [SuperBrawl.pappi()])
    [pappi] = units(key, SuperBrawl.pappi())
    {x, y, z} = position(pappi)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @brawl) end, 3_000)
    use_unit(key, guid, pappi)
    assert wait_until(fn -> running(key, guid, @brawl) != nil end, 5_000)
    {key, guid, area, pappi.entity.guid}
  end

  defp boxers(key), do: alive_units(key, SuperBrawl.opponents())

  # The living and dead creatures of the residence: the ids of those of `known` left out.
  defp newcomers(key, known) do
    for %{entity: e} <- BezgelorWorld.Zone.Creatures.list(zone_state(key).zone_creatures),
        not MapSet.member?(known, e.guid),
        do: e.creature_id
  end

  # The plugs with a layout: `{plug, plot}`, 1x2 plugs on plot 1 and 1x1 plugs on plot 2.
  defp plugs_with_layout do
    one_by_one = BezgelorData.Housing.plug(527).housingPlotTypeId

    for plug <- BezgelorData.Store.list(:housing_plug_items),
        PlugChallenges.challenges(plug.id) != [],
        Enum.any?(0..3, &(PlugChallenges.layout(PlugChallenges.plug_world(plug, &1)) != [])),
        do: {plug.id, if(plug.housingPlotTypeId == one_by_one, do: 2, else: 1)}
  end

  @tag timeout: 240_000
  test "a challenge plug taken away leaves nothing behind, nor what its units had brought", %{
    owner: owner,
    state: state
  } do
    {state, key} = at_home(state, owner)
    guid = player(key)
    known = for %{entity: e} <- BezgelorWorld.Zone.Creatures.list(zone_state(key).zone_creatures), into: MapSet.new(), do: e.guid
    plugs = plugs_with_layout()
    assert length(plugs) >= length(PlugChallenges.layout_worlds()) - 1

    left =
      for {plug, plot} <- plugs, reduce: [] do
        left ->
          {_, _} = Commands.run(["plug", "#{plot}", "#{plug}"], state)
          stands? = fn -> match?(%{^plot => {{^plug, _}, [_ | _]}}, zone_state(key).housing[:challenge_units]) end
          assert wait_until(stands?, 5_000), "plug #{plug} did not come up"
          # (a player there, for what comes only then)
          stand(key, guid, HousingPlugs.challenge_plots(zone_state(key))[plot].area, {0.0, 0.5, 0.0})
          Process.sleep(600)
          {_, _} = Commands.run(["unplug", "#{plot}"], state)
          assert wait_until(fn -> not is_map_key(zone_state(key).housing[:challenge_units], plot) end, 5_000)

          case newcomers(key, known) do
            [] -> left
            ids -> [{plug, Enum.frequencies(ids)} | left]
          end
      end

    assert left == []
  end

  test "the Boxing Gym: P.A.P.P.I. starts Super Brawl!, a round waits for a player in the ring, and the last of twelve completes it",
       %{owner: owner, state: state} do
    {key, guid, area, pappi} = gym(state, owner)
    assert running(key, guid, @brawl).duration == 900_000
    assert head_says?(SuperBrawl.welcome(), 2_000)

    # Outside the ring nobody comes.
    Process.sleep(3 * SuperBrawl.watch_ms())
    assert boxers(key) == []
    stand(key, guid, area, {0.5, 1.5, 0.0})

    for {round, i} <- Enum.with_index(SuperBrawl.card(), 1) do
      assert wait_until(fn -> boxers(key) != [] end, 3_000)
      assert head_says?(SuperBrawl.announcement(i), 1_000)
      out = boxers(key)
      ids = out |> Enum.map(& &1.entity.creature_id) |> Enum.sort()
      assert ids in Enum.map(round, &Enum.sort/1)

      for %{entity: e} = c <- out do
        assert e.level == SuperBrawl.level(e.creature_id)
        {x, y, z} = position(c)
        {x0, y0, z0} = PlugChallenges.place({0.0, 0.0, 0.0}, area)
        assert SuperBrawl.in_ring?({x - x0, y - y0, z - z0})
      end

      if i == 1,
        do:
          assert(
            wait_until(fn -> Enum.any?(boxers(key), &(&1.ai.state == :combat)) end, 5_000)
          )

      for unit <- guids(out), do: kill(key, guid, unit)

      if i < 12 do
        # The next round is some seconds away.
        assert wait_until(fn -> match?(%{beaten: ^i}, script_state(key, "BoxingGymPappi")) end, 2_000)
        assert boxers(key) == []
        assert match?(%{count: 0}, running(key, guid, @brawl))
        script_states(key, pappi, &%{&1 | at: System.monotonic_time(:millisecond)})
      end
    end

    assert wait_until(fn -> running(key, guid, @brawl) == nil end, 2_000)
    assert completed?(key, guid, @brawl)
    assert head_says?(SuperBrawl.won(), 2_000)
    assert script_state(key, "BoxingGymPappi") == nil
    assert units(key, SuperBrawl.health()) == []
    assert units(key, SuperBrawl.center_ring()) == []
  end

  test "Super Brawl!: the opponents give no loot and no experience, the challenge's reward is what counts", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, _pappi} = gym(state, owner)
    stand(key, guid, area, {0.5, 1.5, 0.0})
    assert wait_until(fn -> boxers(key) != [] end, 3_000)
    for unit <- guids(boxers(key)), do: assert(paid(key, guid, unit) == {0, []})
  end

  # What a player gets for unit `unit` at the player's own level: `{the experience, the unit's drops}`.
  defp paid(key, guid, unit) do
    level = player_unit(key, guid).level
    Instance.update_creature(key, unit, &put_in(&1.entity.level, level))
    before = zone_state(key).player_info[guid].character.total_xp
    kill(key, guid, unit)
    drops = Instance.loot_list(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))).drops

    {zone_state(key).player_info[guid].character.total_xp - before,
     Enum.filter(drops, &(&1.owner == unit))}
  end

  test "Super Brawl!: the Health Powerup heals a hurt player once, and lies there again later", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, pappi} = gym(state, owner)
    assert wait_until(fn -> length(units(key, SuperBrawl.health())) == 1 end, 2_000)

    # Its letters, 0.6 m down from their middle, are clear of the ring's floor.
    [sign] = units(key, SuperBrawl.health())
    {_, floor, _} = PlugChallenges.place(SuperBrawl.health_spot(), area)
    assert elem(position(sign), 1) - 0.6 > floor + 1.0

    # Not for a player in full health.
    stand(key, guid, area, SuperBrawl.health_spot())
    Process.sleep(600)
    assert length(units(key, SuperBrawl.health())) == 1

    # (away from it, and hurt)
    stand(key, guid, area, {9.3, 0.1, 17.0})
    Process.sleep(400)
    %{max_health: max} = player_unit(key, guid)
    hurt = div(max, 4)
    in_zone(key, &put_in(&1, [:entities, guid, Access.key(:health)], hurt))
    stand(key, guid, area, SuperBrawl.health_spot())

    assert wait_until(fn -> player_unit(key, guid).health >= hurt + 0.3 * max end, 2_000)
    assert wait_until(fn -> units(key, SuperBrawl.health()) == [] end, 1_000)
    assert HealthPowerup.replenish() == 75_204

    script_states(key, pappi, &%{&1 | health: System.monotonic_time(:millisecond)})
    assert wait_until(fn -> length(units(key, SuperBrawl.health())) == 1 end, 2_000)
  end

  test "Super Brawl!: the opponents are gone when the run ends", %{owner: owner, state: state} do
    {key, guid, area, _pappi} = gym(state, owner)
    stand(key, guid, area, {0.5, 1.5, 0.0})
    assert wait_until(fn -> boxers(key) != [] end, 3_000)
    clock_on(key, guid, @brawl, 900_000)
    assert wait_until(fn -> running(key, guid, @brawl) == nil end, 3_000)
    refute completed?(key, guid, @brawl)
    assert wait_until(fn -> boxers(key) == [] end, 2_000)
    assert units(key, SuperBrawl.center_ring()) == []
  end

  # -- two plugs of one kind on a residence: a run belongs to the plot it began on --------------------------

  # Plug `plug` on the plots 1 and 6, each with its unit `id`: `{state, key, guid, [{area, unit}]}`.
  defp two_plugs(state, owner, plug, id) do
    {state, key} = at_home(state, owner)
    for plot <- [1, 6], do: Commands.run(["plug", "#{plot}", "#{plug}"], state)
    assert wait_until(fn -> length(units(key, id)) == 2 end, 5_000)
    plots = HousingPlugs.challenge_plots(zone_state(key))

    places =
      for plot <- [1, 6] do
        area = plots[plot].area
        {area, Enum.find(units(key, id), &PlugChallenges.inside?(area, position(&1)))}
      end

    {state, key, player(key), places}
  end

  # The script's state of a unit.
  defp state_of(key, unit) do
    Enum.find_value(zone_state(key).scripts.instances, fn
      {{:creature, guid, _}, %{state: state}} when guid == unit.entity.guid -> {:state, state}
      _ -> nil
    end)
    |> elem(1)
  end

  # The 10 s the challenge gives to come back to its plot run.
  defp leaving?(key, guid, id), do: running(key, guid, id).area_fail_at != nil

  test "two Boxing Gyms: a brawl stays in the one it began in, and the other one's ring is off its plot",
       %{
         owner: owner,
         state: state
       } do
    {_state, key, guid, [{one, pappi}, {two, other}]} =
      two_plugs(state, owner, 521, SuperBrawl.pappi())

    stand(key, guid, one, {0.5, 1.5, 0.0})
    assert wait_until(fn -> unlocked?(key, guid, @brawl) end, 3_000)
    use_unit(key, guid, pappi)
    assert wait_until(fn -> running(key, guid, @brawl) != nil end, 5_000)
    stand(key, guid, one, {0.5, 1.5, 0.0})
    assert wait_until(fn -> boxers(key) != [] end, 3_000)

    # Over to the other ring: no second brawl there, and the run's time to come back runs.
    stand(key, guid, two, {0.5, 1.5, 0.0})

    assert soon?(fn -> leaving?(key, guid, @brawl) end, 3_000),
           "the other gym is taken for the run's own plot"

    use_unit(key, guid, other)
    stand(key, guid, two, {0.5, 1.5, 0.0})
    Process.sleep(4 * SuperBrawl.watch_ms())
    assert state_of(key, other) == nil, "a second brawl runs in the other gym"
    assert Enum.all?(boxers(key), &(not PlugChallenges.inside?(two, position(&1))))

    # A final opponent beaten from here (Golrath, whom the challenge itself counts) is none of the run's.
    beaten = fn ->
      golrath = %BezgelorCore.Entity{creature_id: 65_149, level: 50}

      after_it =
        PlayerChallenges.killed(zone_state(key), [guid], golrath, fn state, _ -> state end)

      PlayerChallenges.running(after_it, guid, @brawl) == nil
    end

    refute beaten.(), "a knock-out in the other gym completed this one's brawl"

    # Back in time: the same brawl goes on.
    stand(key, guid, one, {0.5, 1.5, 0.0})
    assert wait_until(fn -> not leaving?(key, guid, @brawl) end, 3_000)
    assert beaten.()
    assert %{beaten: 0, out?: true} = state_of(key, pappi)

    # Not back in time: it fails, and the next one is the other gym's.
    stand(key, guid, two, {0.5, 1.5, 0.0})
    assert wait_until(fn -> running(key, guid, @brawl) == nil end, 14_000)
    assert wait_until(fn -> state_of(key, pappi) == nil end, 2_000)
    Instance.activity(key, {:challenge, guid, :clear_cooldown, @brawl, 1})
    use_unit(key, guid, other)
    assert wait_until(fn -> running(key, guid, @brawl) != nil end, 5_000)
    assert wait_until(fn -> state_of(key, other) != nil end, 2_000)
    assert state_of(key, pappi) == nil
  end

  test "two Trench Battlefields of one faction: an assault runs on the plot it began on alone", %{
    owner: owner,
    state: state
  } do
    {_state, key, guid, [{one, control}, {two, other}]} = two_plugs(state, owner, 365, @control)
    stand(key, guid, one, {0.0, 1.0, 0.0})
    assert wait_until(fn -> unlocked?(key, guid, @trench) end, 3_000)
    use_unit(key, guid, control)
    assert wait_until(fn -> running(key, guid, @trench) != nil end, 5_000)
    assert wait_until(fn -> state_of(key, control) != nil end, 2_000)

    stand(key, guid, two, {0.0, 1.0, 0.0})

    assert soon?(fn -> leaving?(key, guid, @trench) end, 3_000),
           "the other trench is taken for the run's own plot"

    Process.sleep(4 * TrenchBattlefield.watch_ms())
    assert state_of(key, other) == nil, "a second assault runs on the other plot"
    assert state_of(key, control) != nil
  end

  # What a pile of the other dump throws out is that plot's.
  test "two Garbage Dumps: a treasure of one does not count for a run of the other", %{
    owner: owner,
    state: state
  } do
    {_state, key, guid, [{_one, pile}, {_two, other}]} = two_plugs(state, owner, 345, 42_276)
    {x, y, z} = position(pile)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> running(key, guid, @dump) != nil end, 3_000)

    {x, y, z} = position(other)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    cast_id = dive(key, guid, other, 42_745)
    Instance.client_side_interaction(key, guid, cast_id, 3)
    Instance.client_side_interaction(key, guid, cast_id, 1)

    assert soon?(fn -> length(units(key, 42_349)) == 1 end, 2_000),
           "no treasure: the other dump's pile runs the challenge"

    [treasure] = units(key, 42_349)
    kill(key, guid, treasure.entity.guid)
    Process.sleep(300)
    assert match?(%{count: 0}, running(key, guid, @dump)), "the other dump's treasure counted"
  end

  test "the Boxing Gym: the ropes throw back who touches them, and leave an opponent open to more damage", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, _pappi} = gym(state, owner)
    stand(key, guid, area, {0.5, 1.5, 0.0})
    assert wait_until(fn -> boxers(key) != [] end, 3_000)
    # Nobody arrives in the ropes.
    Process.sleep(1_200)
    assert Enum.all?(boxers(key), &(aura(&1, BoxingRopes.open()) == nil))
    refute has_aura?(key, guid, BoxingRopes.ropes())

    # Nor does it reach who stands outside, by P.A.P.P.I.
    stand(key, guid, area, {9.5, 0.1, 14.0})
    Process.sleep(1_200)
    refute has_aura?(key, guid, BoxingRopes.ropes())

    # A player at the ropes is pulled back in.
    stand(key, guid, area, {10.5, 1.4, -5.0})
    assert wait_until(fn -> has_aura?(key, guid, BoxingRopes.ropes()) end, 2_000)
    stand(key, guid, area, {0.5, 1.5, 0.0})
    assert wait_until(fn -> not has_aura?(key, guid, BoxingRopes.ropes()) end, 2_000)

    # An opponent there is thrown back towards the middle and open to more damage, once in 15 s.
    [boxer | _] = guids(boxers(key))
    at_ropes = fn -> place(key, boxer, PlugChallenges.place({-9.5, 1.4, -5.0}, area)) end
    at_ropes.()
    open? = fn -> aura(hd(for(b <- boxers(key), b.entity.guid == boxer, do: b)), BoxingRopes.open()) != nil end
    assert wait_until(open?, 2_000)
    assert wait_until(fn -> script_state(key, "BoxingRopes") == [boxer] end, 1_000)
    assert wait_until(fn -> not open?.() end, 6_000)
    Process.sleep(500)

    for _ <- 1..4 do
      at_ropes.()
      Process.sleep(400)
      refute open?.()
    end
  end

  test "the Shade's Pyre: the first big ledge starts Climbing the Pyre, the top completes it", %{
    owner: owner,
    state: state
  } do
    ids = [ClimbingThePyre.base(), ClimbingThePyre.top()]
    {key, guid, area} = plug_up(state, owner, 2, 527, ids)
    [base, top] = Enum.map(ids, fn id -> hd(units(key, id)) end)

    # On the ground below: nothing.
    stand(key, guid, area, {3.0, -0.5, 13.0})
    assert wait_until(fn -> unlocked?(key, guid, @pyre) end, 3_000)
    Process.sleep(600)
    assert running(key, guid, @pyre) == nil

    Instance.player_moved(key, guid, position(base), nil)
    assert wait_until(fn -> match?(%{count: 0}, running(key, guid, @pyre)) end, 3_000)
    assert running(key, guid, @pyre).duration == 300_000

    Instance.player_moved(key, guid, position(top), nil)
    assert wait_until(fn -> completed?(key, guid, @pyre) end, 3_000)
  end

  defp snow(key), do: units(key, IceShapersPrize.formation())

  # High over the lair, where no snow forms: a player who stays where they got one may get the next there.
  @over_the_lair {13.0, 75.0, 28.0}

  # The player is in a snow formation as soon as one is there, and out of the snow's way again.
  defp into_snow(key, guid, area) do
    assert wait_until(fn -> snow(key) != [] end, 2 * IceShapersPrize.summon_ms() + 2_000)
    [formation | _] = snow(key)
    Instance.player_moved(key, guid, position(formation), nil)
    stand(key, guid, area, @over_the_lair)
    formation
  end

  test "Ice-Shaper's Lair: snow comes while a player is there and melts; the first got starts Ice-Shaper's Prize and counts, the 15th completes it",
       %{owner: owner, state: state} do
    {key, guid, area} =
      plug_up(state, owner, 1, 551, [IceShapersPrize.ice_shaper(), IceShapersPrize.squall()])

    # Nobody on the plot: no snow.
    Process.sleep(IceShapersPrize.summon_ms() + IceShapersPrize.summon_cast_ms() + 500)
    assert snow(key) == []

    stand(key, guid, area, @over_the_lair)
    assert wait_until(fn -> unlocked?(key, guid, @prize) end, 3_000)
    assert wait_until(fn -> length(snow(key)) == IceShapersPrize.summoned() end, 7_000)
    [first | _] = guids(snow(key))
    assert running(key, guid, @prize) == nil
    # It melts.
    assert wait_until(fn -> first not in guids(snow(key)) end, IceShapersPrize.melt_ms() + 1_000)

    formation = into_snow(key, guid, area)
    assert wait_until(fn -> match?(%{count: 1}, running(key, guid, @prize)) end, 2_000)
    assert running(key, guid, @prize).duration == 180_000
    assert wait_until(fn -> formation.entity.guid not in guids(snow(key)) end, 1_000)

    formation = into_snow(key, guid, area)
    assert wait_until(fn -> match?(%{count: 2}, running(key, guid, @prize)) end, 2_000)
    assert wait_until(fn -> formation.entity.guid not in guids(snow(key)) end, 1_000)

    # (twelve more)
    in_zone(key, fn state ->
      put_in(
        state,
        [:player_challenges, guid, :challenges, Access.key(:active), @prize, :count],
        14
      )
    end)

    into_snow(key, guid, area)
    assert wait_until(fn -> completed?(key, guid, @prize) end, 2_000)
  end

  test "Ice-Shaper's Lair: a cyclone throws the player who gets into it", %{owner: owner, state: state} do
    {key, guid, area} = plug_up(state, owner, 1, 551, [IceShapersPrize.squall()])
    assert length(units(key, IceShapersPrize.squall())) == 3
    trace_rows(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))
    stand(key, guid, area, {-1.0, 0.0, -2.0})
    Process.sleep(400)
    [north | _] = Enum.sort_by(units(key, IceShapersPrize.squall()), &abs(elem(position(&1), 0) - elem(PlugChallenges.place({-1.0, 0.0, 4.0}, area), 0)))
    {x, y, z} = position(north)
    at = {x, y, z - 2.0}
    Instance.player_moved(key, guid, at, nil)

    # The client flies the throw: its row is listed for the player, and the server moves nobody.
    assert launched(guid) == IceShapersPrize.blast()
    assert player_unit(key, guid).position == at
  end

  # Squirg Run started at the Shady Skull on plot 1: `{key, guid, area, the skull's unit}`.
  defp playground(state, owner) do
    {key, guid, area} = plug_up(state, owner, 1, 560, [SquirgRun.skull()])
    [skull] = units(key, SquirgRun.skull())
    {x, y, z} = position(skull)
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
    assert wait_until(fn -> unlocked?(key, guid, @squirg) end, 3_000)
    use_unit(key, guid, skull)
    assert wait_until(fn -> running(key, guid, @squirg) != nil end, 5_000)
    {key, guid, area, skull.entity.guid}
  end

  defp zombies(key), do: alive_units(key, SquirgRun.zombie_ids())

  test "the Zombie Playground: a station gives its element, which kills the zombies weak to it and no other; a hazard takes it",
       %{owner: owner, state: state} do
    {key, guid, area, _skull} = playground(state, owner)
    assert running(key, guid, @squirg).duration == 180_000
    assert banner(759_913, 1_000)
    %{fire: fire, water: water} = SquirgRun.elements()

    # A globe in its colour marks each station.
    for {_, %{globe: globe, station: at}} <- SquirgRun.elements() do
      assert wait_until(fn -> units(key, globe) != [] end, 1_000)
      [unit] = units(key, globe)
      assert BezgelorWorld.Script.Context.distance(position(unit), PlugChallenges.place(at, area)) < 0.1
    end

    # Four come together, one of each kind, and go for the player.
    assert wait_until(fn -> length(zombies(key)) == 4 end, SquirgRun.first_ms() + 1_000)
    assert Enum.sort(for z <- zombies(key), do: z.entity.creature_id) == SquirgRun.zombie_ids()
    assert wait_until(fn -> Enum.all?(zombies(key), &(&1.ai.state == :combat)) end, 1_000)

    # One element at a time.
    stand(key, guid, area, fire.station)
    assert wait_until(fn -> has_aura?(key, guid, fire.aura) end, 1_500)
    stand(key, guid, area, water.station)
    assert wait_until(fn -> has_aura?(key, guid, water.aura) end, 1_500)
    refute has_aura?(key, guid, fire.aura)

    # A zombie weak to it dies within its reach; one weak to another does not, however near. (Between the stations,
    # where no hazard is near: one would take the element away.)
    [weak] = alive_units(key, water.zombie) |> Enum.take(1)
    [other] = alive_units(key, fire.zombie) |> Enum.take(1)
    clear = PlugChallenges.place({0.5, 0.1, -18.0}, area)
    Instance.player_moved(key, guid, clear, nil)

    # (held there: a zombie takes its own place about the player)
    for _ <- 1..10 do
      place(key, other.entity.guid, clear)
      Process.sleep(100)
    end

    assert other.entity.guid in guids(zombies(key))

    assert wait_until(
             fn ->
               place(key, weak.entity.guid, clear)
               weak.entity.guid not in guids(zombies(key))
             end,
             2_000
           )

    # One kill does not complete it.
    assert match?(%{count: 0}, running(key, guid, @squirg))

    stand(key, guid, area, water.station)
    assert wait_until(fn -> has_aura?(key, guid, water.aura) end, 1_500)
    stand(key, guid, area, hd(SquirgRun.hazards()))
    assert wait_until(fn -> not has_aura?(key, guid, water.aura) end, 1_500)
    assert wait_until(fn -> has_aura?(key, guid, 87_325) end, 1_500)

    # Blind for as long as they are in it.
    Process.sleep(1_200)
    assert has_aura?(key, guid, 87_325)
    stand(key, guid, area, {0.0, 0.1, -16.0})
    assert wait_until(fn -> not has_aura?(key, guid, 87_325) end, 1_000)
    Process.sleep(1_200)
    refute has_aura?(key, guid, 87_325)
  end

  test "Squirg Run: the zombies give no loot and no experience, the challenge's reward is what counts", %{
    owner: owner,
    state: state
  } do
    {key, guid, _area, _skull} = playground(state, owner)
    assert wait_until(fn -> length(zombies(key)) == 4 end, SquirgRun.first_ms() + 1_000)
    for unit <- guids(zombies(key)), do: assert(paid(key, guid, unit) == {0, []})
  end

  test "Squirg Run: every zombie down completes it, and the players on the plot are taken to the landing pad", %{
    owner: owner,
    state: state
  } do
    {key, guid, _area, skull} = playground(state, owner)

    downed =
      Enum.reduce_while(1..200, 0, fn _, downed ->
        out = guids(zombies(key))
        assert length(out) <= SquirgRun.out_at_once()
        for unit <- out, do: kill(key, guid, unit)

        if running(key, guid, @squirg) == nil do
          {:halt, downed + length(out)}
        else
          # (the next one is due)
          script_states(key, skull, fn
            %{next: _} = s -> %{s | next: System.monotonic_time(:millisecond)}
            s -> s
          end)

          Process.sleep(100)
          {:cont, downed + length(out)}
        end
      end)

    assert downed == SquirgRun.zombies()
    assert completed?(key, guid, @squirg)
    {:ok, %{position: landing}} = BezgelorProtocol.Teleport.world_location(17_419)

    assert wait_until(
             fn -> BezgelorWorld.Script.Context.distance(player_unit(key, guid).position, landing) < 1.0 end,
             SquirgRun.way_out_ms() + 2_000
           )
  end

  test "Squirg Run: the zombies, the hazards and the globes are gone when the clock runs out, and a blinded player sees again", %{
    owner: owner,
    state: state
  } do
    {key, guid, area, _skull} = playground(state, owner)
    assert wait_until(fn -> length(zombies(key)) == 4 end, SquirgRun.first_ms() + 1_000)
    assert length(units(key, SquirgRun.hazard())) == length(SquirgRun.hazards())
    stand(key, guid, area, hd(SquirgRun.hazards()))
    assert wait_until(fn -> has_aura?(key, guid, 87_325) end, 1_500)
    clock_on(key, guid, @squirg, 180_000)
    assert wait_until(fn -> running(key, guid, @squirg) == nil end, 3_000)
    refute completed?(key, guid, @squirg)
    assert wait_until(fn -> zombies(key) == [] and units(key, SquirgRun.hazard()) == [] end, 2_000)
    for {_, %{globe: globe}} <- SquirgRun.elements(), do: assert(units(key, globe) == [])
    assert wait_until(fn -> not has_aura?(key, guid, 87_325) end, 1_000)
  end

  defp unit_state(key, unit) do
    Enum.find_value(zone_state(key).scripts.instances, fn
      {{:creature, ^unit, _}, %{state: s}} -> s
      _ -> nil
    end)
  end

  # -- started without the unit, off the plot and back, taken away in the middle, two of a kind -------------------

  # A plug on a plot (and facing, where its scenery asks for one), the unit whose use starts its challenge, and that
  # challenge. (Evasive Maneuvers starts on a platform: below.)
  @started_by_a_unit [
    {"Gold Grab", ["6", "283"], @detonator, @gold_grab},
    {"When Cubigs Fly", ["4", "141"], @feeder, @cubigs},
    {"Ice Anomalies", ["1", "366", "2"], @scanner, @anomalies},
    {"Grounding the Storm", ["3", "349"], @container, @storm},
    {"Shiny Vind Chase", ["1", "344", "2"], @incense, @vind_chase},
    {"That's the Spirit!", ["5", "128"], @zapper, @spirits},
    {"Heart and Souls", ["1", "348", "2"], HeartAndSouls.crypt(), @souls},
    {"Steamglider Flurry", ["2", "193"], SteamgliderFlurry.launcher(), @flurry},
    {"Give 'Em the Boot", ["2", "515"], GiveEmTheBoot.box(), @boot},
    {"Tower Defender", ["1", "220", "2"], TowerDefender.book(), @defender},
    {"Making It Snow", ["2", "529"], MakingItSnow.translocator(), @snow}
  ]

  for {name, args, unit, id} <- @started_by_a_unit do
    test "#{name}: the client's Start button brings what the use of its unit does", %{owner: owner, state: state} do
      {key, guid} = plug_by(state, owner, unquote(args), unquote(unit))
      refute brought?(key, guid, unquote(id))
      press_start(key, guid, unquote(id))
      assert running(key, guid, unquote(id)) != nil
      assert wait_until(fn -> brought?(key, guid, unquote(id)) end, 3_000), "the challenge runs with nothing to do in it"
    end
  end

  # What the use of the start unit brings.
  defp brought?(key, _guid, @gold_grab), do: Enum.any?(units(key, @mine_spot), &unit_state(key, &1.entity.guid).blasting)
  defp brought?(key, _guid, @cubigs), do: units(key, @bigpig) != []
  defp brought?(key, _guid, @anomalies), do: units(key, @anomaly) != []
  defp brought?(key, _guid, @storm), do: script_state(key, "ElectrostaticContainer").storm_from != nil
  defp brought?(key, _guid, @vind_chase), do: units(key, @vind) != []
  defp brought?(key, guid, @spirits), do: has_aura?(key, guid, ThatsTheSpirit.equipped())
  defp brought?(key, guid, @souls), do: has_aura?(key, guid, HeartAndSouls.grave_tag())
  defp brought?(key, guid, @flurry), do: has_aura?(key, guid, SteamgliderFlurry.equipped())
  defp brought?(key, guid, @boot), do: has_aura?(key, guid, GiveEmTheBoot.kicks())
  defp brought?(key, guid, @defender), do: has_aura?(key, guid, TowerDefender.powers())
  defp brought?(key, guid, @snow), do: has_aura?(key, guid, MakingItSnow.device())

  # A plug (`!house plug`'s words) put up, and the player beside its start unit with the challenge unlocked: `{key, guid}`.
  defp plug_by(state, owner, args, unit) do
    {state, key} = at_home(state, owner)
    {_reply, _state} = Commands.run(["plug" | args], state)
    assert wait_until(fn -> units(key, unit) != [] end, 5_000)
    guid = player(key)
    beside(key, guid, unit)
    [index | _] = args
    %{challenges: [id | _]} = HousingPlugs.challenge_plots(zone_state(key))[String.to_integer(index)]
    assert wait_until(fn -> unlocked?(key, guid, id) end, 3_000)
    {key, guid}
  end

  defp beside(key, guid, unit) do
    {x, y, z} = position(hd(units(key, unit)))
    Instance.player_moved(key, guid, {x + 1.0, y, z}, nil)
  end

  # The client's Start (and Retry) button of the challenge log.
  defp press_start(key, guid, id),
    do: Instance.activity(key, guid, {:challenge, %{challenge_id: id, choice: :activate}})

  # `!house unplug`, by the owner from inside.
  defp unplug(key, owner, plot) do
    {_, _} = Commands.run(["unplug", "#{plot}"], in_house(key, owner))
    assert wait_until(fn -> not is_map_key(zone_state(key).housing[:challenge_units], plot) end, 5_000)
  end

  # The owner's session, in the residence.
  defp in_house({world, instance} = key, owner),
    do: %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        character: owner,
        character_name: owner.name,
        account_id: owner.account_id,
        world_id: world,
        instance_id: instance,
        zone_key: key,
        entity_guid: player(key)
      }
    }

  # Off plot `area`, on no other.
  defp step_off(key, guid, area),
    do: Instance.player_moved(key, guid, {area.x_max + 6.0, area.y, area.z_max + 6.0}, nil)

  test "Evasive Maneuvers by the Start button: the clock runs from the start of the sequence, and Retry begins another", %{
    owner: owner,
    state: state
  } do
    {key, guid, area} = hazard_course(state, owner)
    to_platform(key, guid, area)
    assert wait_until(fn -> unlocked?(key, guid, @evasive) end, 3_000)
    press_start(key, guid, @evasive)
    assert %{deadline: early} = running(key, guid, @evasive)
    assert wait_until(fn -> script_state(key, "HazardTrainingConsole").run != nil end, 1_000)
    Process.sleep(1_200)
    hazard_step(key, &(&1 == :begin))
    assert wait_until(fn -> match?(%{deadline: d} when d >= early + 1_000, running(key, guid, @evasive)) end, 3_000)
    assert %{run: %{players: %{^guid => 0}}} = script_state(key, "HazardTrainingConsole")

    # The run is lost, and Retry pressed at once: the sequence is over for its only player, and another one begins.
    :ok = Instance.activity(key, {:challenge, guid, :abandon, @evasive, 1})
    press_start(key, guid, @evasive)
    assert wait_until(fn -> match?(%{run: %{players: none}} when none == %{}, script_state(key, "HazardTrainingConsole")) end, 2_000)
    assert running(key, guid, @evasive) != nil
  end

  test "a runner off the plot for a moment finds the minigame as it was: the Bigpig, the storm and the charges", %{
    owner: owner,
    state: state
  } do
    {state, key} = at_home(state, owner)
    guid = player(key)

    for {[plot | _] = args, unit, id, name} <- [
          {["4", "141"], @feeder, @cubigs, "CubigFeeder"},
          {["3", "349"], @container, @storm, "ElectrostaticContainer"},
          {["6", "283"], @detonator, @gold_grab, "GoldGrabDetonator"}
        ] do
      {_reply, _state} = Commands.run(["plug" | args], state)
      assert wait_until(fn -> units(key, unit) != [] end, 5_000)
      beside(key, guid, unit)
      assert wait_until(fn -> unlocked?(key, guid, id) end, 3_000)
      trigger(key, name, :on_activate, [%{guid: guid}, %{creature_id: unit}, :activate])
      assert wait_until(fn -> brought?(key, guid, id) end, 3_000)

      step_off(key, guid, HousingPlugs.challenge_plots(zone_state(key))[String.to_integer(plot)].area)
      # (longer than any of the three looks or strikes: the client gives ten seconds to come back)
      Process.sleep(6_000)
      assert running(key, guid, id) != nil
      assert brought?(key, guid, id), "#{name}: the minigame went while its runner was off the plot"
      beside(key, guid, unit)
      :ok = Instance.activity(key, {:challenge, guid, :abandon, id, 1})
      assert wait_until(fn -> not brought?(key, guid, id) end, GoldGrab.channel_ms() + 6_000), "#{name}: it outlived its run"
    end
  end

  test "a plug taken away in the middle of its challenge takes the Bigpig, the ice and the station's boost along", %{
    owner: owner,
    state: state
  } do
    {key, guid} = plug_by(state, owner, ["4", "141"], @feeder)
    use_feeder(key, guid)
    assert wait_until(fn -> units(key, @bigpig) != [] end, 3_000)
    unplug(key, owner, 4)
    assert units(key, @bigpig) == []

    {_reply, _state} = Commands.run(["plug", "1", "366", "2"], in_house(key, owner))
    assert wait_until(fn -> units(key, @scanner) != [] end, 5_000)
    area = HousingPlugs.challenge_plots(zone_state(key))[1].area
    [{x, _, z} | _] = IceAnomalies.spots(area)
    Instance.player_moved(key, guid, {x, area.y, z}, nil)
    assert wait_until(fn -> has_aura?(key, guid, IceAnomalies.slippery()) end, 3_000)
    unplug(key, owner, 1)
    refute has_aura?(key, guid, IceAnomalies.slippery())

    {_reply, _state} = Commands.run(["plug", "3", "349"], in_house(key, owner))
    assert wait_until(fn -> units(key, @container) != [] end, 5_000)
    beside(key, guid, @container)
    assert wait_until(fn -> boosted?(key, guid) end, 3_000)
    unplug(key, owner, 3)
    refute boosted?(key, guid)
  end

  test "two Weather Control Stations: the boost stays on a player who goes from one to the other, and goes with both", %{
    owner: owner,
    state: state
  } do
    {key, guid, a} = plug_up(state, owner, 2, 349, [@container])
    {_reply, _state} = Commands.run(["plug", "3", "349"], in_house(key, owner))
    assert wait_until(fn -> length(units(key, @container)) == 2 end, 5_000)
    b = HousingPlugs.challenge_plots(zone_state(key))[3].area
    stand(key, guid, a, {0.0, 0.5, 0.0})
    assert wait_until(fn -> boosted?(key, guid) end, 3_000)

    # (which of the two looks first is chance: there and back)
    kept =
      for to <- [b, a, b, a] do
        stand(key, guid, to, {0.0, 0.5, 0.0})
        Process.sleep(2 * GroundingTheStorm.watch_ms() + 200)
        boosted?(key, guid)
      end

    assert kept == [true, true, true, true]
    step_off(key, guid, b)
    assert wait_until(fn -> not boosted?(key, guid) end, 2 * GroundingTheStorm.watch_ms() + 500)
  end
end
