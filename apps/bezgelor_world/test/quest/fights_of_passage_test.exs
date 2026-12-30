defmodule BezgelorWorld.Quest.FightsOfPassageTest do
  @moduledoc """
  "Fights of Passage" (Quest2 5420, Deradune; GitHub #1308): "Survive the Rite of Passage" (QuestObjective 7965) was done by
  killing the Sacrificial Warpig (Creature2 23138, 1 health) the world capture holds at the foot of the Bloodfire Altar's stairs.

  Six recordings of the live servers (2014 to 2017) show the rite, public event 577: a countdown of 60 s, the warpig that runs up
  to the middle of the altar, and after its death Ekor (22944), Galthaz (22945) and Teresh (22946), one after the other; the quest
  is done as Teresh falls, and the next countdown begins at once. `BezgelorWorld.Scripts.FightsOfPassage` plays it.
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Blow do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_timer({:kill, guid}, _data, _ctx), do: [{:hurt, guid, 100_000_000, nil}]
  end

  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.CreatureAbilityRotation

  @quest 5420
  @event 577
  @countdown 4654
  @sacrifice 2616
  @kill_ekor 2617
  @kill_galthaz 2618
  @kill_teresh 2619

  @warpig 23_138
  @ekor 22_944
  @galthaz 22_945
  @teresh 22_946
  @orb 22_996

  @friendly_dominion 170
  @hates_player 218

  # Spell4 78242 "Rite of Passage" (25 % assault power, 30 minutes) and 78309 (the red sky over the altar).
  @blessing 78_242
  @red_sky 78_309

  # VisualEffect "Fire_BloodAltar_Buff_RED".
  @red_column 11_945

  # The middle of the altar (WorldLocation2 16604, 22 m), a place on it, one in Bloodfire Village, and the foot of its stairs.
  @altar {-5674.2, -978.8, -467.2}
  @beside {-5670.0, -978.8, -470.0}
  @before_galthaz {-5680.0, -978.8, -468.0}
  @village {-5674.2, -980.0, -540.0}
  @stairs {-5674.3, -981.2, -501.4}

  setup do
    scripts = [
      {:public_event, [@event], BezgelorWorld.Scripts.FightsOfPassage, nil},
      {:map, :all, Blow, nil}
    ]

    {:ok, zone: start_zone(scripts: scripts, public_events: [Definitions.get(@event)])}
  end

  test "nothing runs while nobody is on the altar", %{zone: zone} do
    visitor(zone, @village)
    # (the zone looks once a second)
    Process.sleep(2_500)
    assert public_events(zone) == %{}
    assert units(zone) == []
  end

  test "whoever steps on the altar begins the countdown, and the warpig runs up when it is over",
       %{zone: zone} do
    visitor(zone, @altar)
    assert opened?(zone, @countdown)
    assert units(zone) == [], "nobody comes before the countdown is over"

    end_countdown(zone)
    assert opened?(zone, @sacrifice)
    pig = await_unit(zone, @warpig)
    assert distance(pig.spawn_position, @stairs) < 1.0
    refute hostile_or_neutral?(pig), "nobody of the Dominion can hit it on its way"

    assert eventually(
             fn ->
               distance(place(zone, pig), @altar) < 3.0 and
                 hostile_or_neutral?(unit(zone, @warpig))
             end,
             8_000
           ),
           "it stands in the middle, to be sacrificed"
  end

  test "the sacrifice calls Ekor and does nothing for the quest", %{zone: zone} do
    {id, guid} = visitor(zone, @altar)
    sacrifice(zone, guid)

    assert opened?(zone, @kill_ekor)
    Process.sleep(500)
    assert progress(id) == [0]
  end

  test "a red column takes the pig's body a second after the sacrifice, and the Blood Orb comes out of it",
       %{zone: zone} do
    {_, guid} = visitor(zone, @altar)
    sacrifice(zone, guid)
    assert bodies(zone) == [@warpig]
    assert unit(zone, @orb) == nil

    assert shown?(@red_column)
    orb = await_unit(zone, @orb)
    assert distance(orb.spawn_position, @altar) < 1.0
    assert eventually(fn -> bodies(zone) == [] end, 1_500), "the pig's body is still there"
  end

  test "Ekor stands there some 7 s after the sacrifice, greets, and 5 s later he fights", %{
    zone: zone
  } do
    {_, guid} = visitor(zone, @altar, health: 1_000_000)
    sacrifice(zone, guid)
    assert opened?(zone, @kill_ekor)
    died = now()

    ekor = await_unit(zone, @ekor, 15_000)
    assert now() - died > 6_500, "retail: 7.2 s after the sacrifice, here #{now() - died} ms"
    assert ekor.entity.faction == @friendly_dominion
    assert said?(193_840)
    refute fights?(zone, @ekor)

    assert eventually(fn -> fights?(zone, @ekor) end, 10_000), "he turns on the player"

    assert now() - died > 11_500,
           "retail: 5 s after he came, here #{now() - died} ms after the sacrifice"
  end

  test "the three ancestors come one by one, each greets first, and the quest is done as the last one falls",
       %{zone: zone} do
    {id, guid} = visitor(zone, @altar, health: 1_000_000)
    sacrifice(zone, guid, :without_waits)

    for {creature, step, line} <- [
          {@ekor, @kill_ekor, 193_840},
          {@galthaz, @kill_galthaz, 193_841},
          {@teresh, @kill_teresh, 193_842}
        ] do
      assert opened?(zone, step)
      assert progress(id) == [0], "not before the last of them is dead"
      assert creatures(zone) -- [@orb] == [], "nobody before the orb has called"

      for timer <- [:summon, :rise], do: fire(zone, timer)
      spirit = await_unit(zone, creature)
      assert creatures(zone) -- [@orb] == [creature], "one at a time"
      assert spirit.entity.faction == @friendly_dominion, "it greets first"
      assert said?(line)
      refute fights?(zone, creature)

      fire(zone, :turn)
      assert eventually(fn -> fights?(zone, creature) end, 2_000), "then it turns on the player"
      damage(zone, spirit.entity.guid, guid, 1_000_000)

      assert eventually(fn -> creatures_of(zone, creature, @altar, 60.0) == [] end, 3_000),
             "the body of #{creature} is still there"
    end

    assert eventually(fn -> progress(id) == [1] end, 3_000)
    assert eventually(fn -> aura?(zone, guid, @blessing) end, 3_000), "the blessing"
    await_packet(:server_story_text_communicator, 3_000)

    # ("The spirits of the great Bloodfire warriors have honored you ...", with the face of Bloodshaman Sorkan)
    assert_action(zone, {:talking_head, ^guid, {:text, 649_345, 10_819}})
    assert opened?(zone, @countdown), "the next rite is prepared at once"
    assert units(zone) == []
  end

  test "each ancestor casts what its cast bar names in the recordings", %{zone: zone} do
    # Furious Strikes, Discouraging Word, Arc of Steel; Ring of Thorns, Cycle of Life; Searing Strikes, Galvanize Armor
    for {creature, spells} <- [
          {@ekor, [54_742, 55_044, 56_425]},
          {@galthaz, [55_595, 55_627]},
          {@teresh, [49_792, 51_516]}
        ] do
      # (2605 and 2607 are the swings)
      abilities = CreatureAbilityRotation.for_creature(creature, [2605, 2607])
      assert {creature, Enum.map(abilities, & &1.spell4_id)} == {creature, spells}
    end

    # (its heal lasts 15 s; the recordings do not show it twice in fights of 19 and 21 s)
    assert %{cooldown_ms: 21_000} =
             @galthaz
             |> CreatureAbilityRotation.for_creature([])
             |> Enum.find(&(&1.spell4_id == 55_627))

    {_, guid} = visitor(zone, @altar, health: 1_000_000)
    hurry_to(zone, guid, @ekor)
    await_spell_start([54_742, 55_044, 56_425], 15_000)
  end

  test "everyone alive on the altar has survived the rite, however late they came; the dead and the absent have the next one",
       %{zone: zone} do
    {fighter, guid} = visitor(zone, @altar)
    {fallen, fallen_guid} = visitor(zone, @beside)
    {away, away_guid} = visitor(zone, @village)
    hurry_to(zone, guid, @teresh)
    {late, _} = visitor(zone, @beside)

    # (the zone looks once a second who is there)
    assert eventually(fn -> map_size(members(zone)) == 3 end, 3_000)
    trigger(zone, "Blow", :on_timer, [{:kill, fallen_guid}, nil])
    fall(zone, guid, @teresh)

    assert eventually(fn -> progress(fighter) == [1] and progress(late) == [1] end, 3_000)
    assert progress(fallen) == [0]
    assert progress(away) == [0]

    go(zone, away_guid, @altar)
    hurry_to(zone, guid, @teresh)
    fall(zone, guid, @teresh)
    assert eventually(fn -> progress(away) == [1] end, 3_000)
  end

  test "the sky over the altar is red from the sacrifice to the end, for who is there", %{
    zone: zone
  } do
    {_, guid} = visitor(zone, @altar)
    {_, other} = visitor(zone, @beside)
    sacrifice(zone, guid, :without_waits)

    assert eventually(
             fn -> aura?(zone, guid, @red_sky) and aura?(zone, other, @red_sky) end,
             3_000
           )

    go(zone, other, @village)
    assert eventually(fn -> not aura?(zone, other, @red_sky) end, 4_000), "not in the village"
    assert aura?(zone, guid, @red_sky)

    for ancestor <- [@ekor, @galthaz, @teresh], do: fall(zone, guid, ancestor)
    assert eventually(fn -> not aura?(zone, guid, @red_sky) end, 3_000)
  end

  test "who steps off in the middle of a fight, or dies in it, finds the ancestor there again, whole, and fights on",
       %{zone: zone} do
    {id, guid} = visitor(zone, @altar, health: 100_000)
    hurry_to(zone, guid, @ekor)
    wound(zone, guid, @ekor)
    go(zone, guid, @village)
    assert eventually(fn -> waits?(zone, @ekor) end, 15_000), "he runs home"

    # (an ordinary creature notices who comes within 12 m; the middle of the altar is farther from him)
    go(zone, guid, @beside)
    assert eventually(fn -> fights?(zone, @ekor) end, 5_000), "he fights who comes back"
    # (the zone looks once a second who is there)
    assert eventually(fn -> map_size(members(zone)) == 1 end, 3_000)
    fall(zone, guid, @ekor)

    come(zone, @galthaz)
    wound(zone, guid, @galthaz)
    trigger(zone, "Blow", :on_timer, [{:kill, guid}, nil])
    assert eventually(fn -> waits?(zone, @galthaz) end, 15_000), "he runs home"

    {:ok, _} = Instance.death_admin(zone, guid, :revive)
    go(zone, guid, @altar)
    go(zone, guid, @before_galthaz)
    assert eventually(fn -> fights?(zone, @galthaz) end, 5_000), "he fights who stands up again"
    for ancestor <- [@galthaz, @teresh], do: fall(zone, guid, ancestor)
    assert eventually(fn -> progress(id) == [1] end, 3_000)
  end

  test "an altar everyone has left goes quiet, and the next visitor begins from the countdown", %{
    zone: zone
  } do
    {_, guid} = visitor(zone, @altar)
    hurry_to(zone, guid, @galthaz)
    go(zone, guid, @village)
    assert eventually(fn -> members(zone) == %{} end, 4_000)
    assert unit(zone, @galthaz), "who comes back soon finds the fight as it was"

    pass_idle_time(zone)

    assert eventually(
             fn -> public_events(zone)[@event][:status] != :active and units(zone) == [] end,
             4_000
           )

    go(zone, guid, @altar)
    assert opened?(zone, @countdown)
  end

  @tag timeout: 300_000
  test "in the world: the captured warpig is gone, and the orb calls Ekor out of the urn in the east" do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 813_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 240_000
      )

    assert creatures_of(zone, @warpig, @altar, 80.0) == []

    {_, guid} = visitor(zone, @altar)
    sacrifice(zone, guid)

    # Spell4 29766 "Summon Spirit", cast at a Warrior Urn (22948; TargetGroup 2377 is the spell's own cast group).
    await_spell_start(29_766, 6_000)
    ekor = await_unit(zone, @ekor, 9_000)
    assert distance(ekor.spawn_position, {-5661.8, -978.8, -465.9}) < 0.5

    assert distance(place(zone, ekor), ekor.spawn_position) < 0.5,
           "he stands still as he greets"
  end

  test "the test bots stand on the altar and fight whoever comes, for as long as a countdown and the fights take" do
    {:ok, %{objectives: [step]}} = Info.get(@quest)
    assert {:holdout, rite} = Knowledge.plan(step)
    assert Knowledge.attackers(rite) == [@warpig, @ekor, @galthaz, @teresh]
    assert rite.world == 22 and distance(rite.position, @altar) < 1.0
    assert Knowledge.holdout_start(rite) == nil
    assert Knowledge.holdout_budget(rite) in 180_000..240_000
  end

  # -- the rite, step by step ------------------------------------------------------------------

  # Take the rite to where `creature` stands and fights, without its waits (`sacrifice/3` holds the script's timers, and
  # `come/2` fires them).
  defp hurry_to(zone, guid, creature) do
    sacrifice(zone, guid, :without_waits)

    for ancestor <- Enum.take_while([@ekor, @galthaz], &(&1 != creature)),
        do: fall(zone, guid, ancestor)

    come(zone, creature)
  end

  defp fall(zone, guid, creature) do
    spirit = come(zone, creature)
    damage(zone, spirit.entity.guid, guid, 1_000_000)
  end

  defp come(zone, creature) do
    step = %{@ekor => @kill_ekor, @galthaz => @kill_galthaz, @teresh => @kill_teresh}[creature]
    assert opened?(zone, step)

    if unit(zone, creature) == nil do
      for timer <- [:summon, :rise, :turn], do: fire(zone, timer)
    end

    await_unit(zone, creature)
  end

  defp fire(zone, timer), do: trigger(zone, "FightsOfPassage", :on_timer, [timer, nil])

  defp sacrifice(zone, guid, waits \\ :with_waits) do
    assert opened?(zone, @countdown)
    if waits == :without_waits, do: hold_timers(zone, script(zone, "FightsOfPassage").id, 1_500)
    end_countdown(zone)
    pig = await_unit(zone, @warpig)
    damage(zone, pig.entity.guid, guid, 10)
  end

  # The dead of the rite that still lie on the altar.
  defp bodies(zone) do
    for id <- [@warpig, @ekor, @galthaz, @teresh],
        c <- creatures_of(zone, id, @altar, 60.0),
        c.ai.state == :dead,
        do: id
  end

  # The minute of the countdown has passed.
  defp end_countdown(zone) do
    change(zone, fn state ->
      put_in(
        state,
        [
          Access.key!(:public_events),
          Access.key!(:events),
          @event,
          Access.key!(:objectives),
          @countdown,
          Access.key!(:activated_at)
        ],
        now() - 60_000
      )
    end)
  end

  # Nobody has been there for the event's idle time.
  defp pass_idle_time(zone) do
    change(zone, fn state ->
      put_in(
        state,
        [Access.key!(:public_events), Access.key!(:empty_since), @event],
        now() - 180_000
      )
    end)
  end

  defp change({world, instance}, fun),
    do: :sys.replace_state(Instance.via_tuple(world, instance), fun)

  # -- who is there ----------------------------------------------------------------------------

  defp visitor(zone, position, opts \\ []) do
    id = 813_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    guid =
      enter(
        zone,
        connection(),
        [
          id: id,
          position: position,
          character: [level: 6, faction_id: 166, race: 5, class: 5, world_zone_id: area(position)]
        ] ++
          opts
      )

    {id, guid}
  end

  # The player walks there, and the client reports the zone it comes into.
  defp go(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    Instance.zone_entered(zone, guid, area(position))
  end

  # The WorldZone of a place: the Bloodfire Altar's own, or Bloodfire Village.
  defp area(@village), do: 484
  defp area(_on_the_altar), do: 1174

  defp members(zone), do: state(zone).public_events.events[@event].members
  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))
  defp now, do: System.monotonic_time(:millisecond)

  defp opened?(zone, objective),
    do:
      eventually(
        fn ->
          match?(%{status: :active}, public_events(zone)[@event]) and active?(zone, objective)
        end,
        4_000
      )

  defp active?(zone, objective),
    do: match?(%{status: :active}, state(zone).public_events.events[@event].objectives[objective])

  # The living units of the rite.
  defp units(zone) do
    for id <- [@warpig, @ekor, @galthaz, @teresh, @orb],
        c <- creatures_of(zone, id, @altar, 60.0),
        c.ai.state != :dead,
        do: c
  end

  defp creatures(zone), do: Enum.map(units(zone), & &1.entity.creature_id)

  # It is hostile, and in combat.
  defp fights?(zone, creature),
    do: match?(%{ai: %{state: :combat}, entity: %{faction: @hates_player}}, unit(zone, creature))

  # The ancestor fights, and has lost a part of its health.
  defp wound(zone, guid, creature) do
    assert eventually(fn -> fights?(zone, creature) end, 2_000)
    damage(zone, unit(zone, creature).entity.guid, guid, 300)
    refute whole?(unit(zone, creature))
  end

  defp whole?(unit), do: unit.entity.health == unit.entity.max_health

  # It stands where it came, whole, and has nobody to fight.
  defp waits?(zone, creature) do
    unit = unit(zone, creature)

    unit.ai.state == :idle and whole?(unit) and
      distance(place(zone, unit), unit.spawn_position) < 1.0
  end

  defp unit(zone, creature), do: Enum.find(units(zone), &(&1.entity.creature_id == creature))

  defp await_unit(zone, creature, timeout \\ 3_000) do
    assert eventually(fn -> unit(zone, creature) != nil end, timeout),
           "no #{creature}: #{inspect(public_events(zone))}"

    unit(zone, creature)
  end

  defp place(zone, unit) do
    c = state(zone).zone_creatures.creatures[unit.entity.guid]
    BezgelorWorld.Zone.CreatureCombat.current_position(c, now())
  end

  # May a player of the Dominion (faction 166) hit it?
  defp hostile_or_neutral?(unit),
    do: BezgelorWorld.Faction.disposition(166, unit.entity.faction) != :friendly

  defp aura?(zone, guid, spell4_id) do
    Enum.any?(Map.get(state(zone).player_info[guid], :auras) || %{}, fn {_, aura} ->
      aura.spell4_id == spell4_id
    end)
  end

  defp progress(id), do: MemoryStore.dump(id).quests[@quest].objectives

  # The next visual effect played on a unit without a spell (ServerCinematicVisualEffectAdd: delay, key, the
  # VisualEffect) is this one.
  defp shown?(visual_effect_id) do
    data = await_packet(:server_cinematic_visual_effect_add, 3_000)
    r = Enum.reduce([32, 32], BezgelorProtocol.PacketReader.new(data), &skip_bits/2)
    {:ok, id, _} = BezgelorProtocol.PacketReader.read_bits(r, 17)
    id == visual_effect_id
  end

  # The next line somebody says in the chat ("[NPC Say]") is this LocalizedText's.
  defp said?(text_id) do
    r = BezgelorProtocol.PacketReader.new(await_packet(:server_chat, 3_000))

    # ServerChat: channel, chat id, three flags, the sender's realm and id, name and realm, presence, then the text
    r = Enum.reduce([14, 64, 3, 14, 64], r, &skip_bits/2)
    {:ok, _name, r} = BezgelorProtocol.PacketReader.read_wide_string(r)
    {:ok, _realm, r} = BezgelorProtocol.PacketReader.read_wide_string(r)
    {:ok, text, _} = BezgelorProtocol.PacketReader.read_wide_string(skip_bits(3, r))

    BezgelorData.get_text(text_id) == {:ok, text}
  end

  defp skip_bits(bits, reader) do
    {:ok, _, reader} = BezgelorProtocol.PacketReader.read_bits(reader, bits)
    reader
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
