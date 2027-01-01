defmodule BezgelorWorld.Zone.BoundedZoneRepliesTest do
  @moduledoc """
  What a zone instance replies to a player's connection is copied into the connection's heap, and a
  connection is killed when its heap passes `max_heap_size` (134,217,728 words, 1 GiB), which the player sees as a
  disconnect (#2489, #2490). In a populated Southern Wilderrun (world 22):

    * the creatures a view sync sends (`CreatureManager.view_diff/7`) and those a world entry sends
      (`CreatureManager.get_creatures_in_range/4`) carry what their packets need, not a patrol's
      whole waypoint list (16,060 words for one creature);
    * a pet that wears its owner's look (`Zone.Pets.mimic/2`: the Stalker's Clone) takes the
      owner's visuals and face bones along, and stays within the bound;
    * `/c guess`, `/c why` for a quest (with the creature index of `TeleportShortcuts` not yet
      built, as after a restart) and a view sync finish in a process capped at 32 MB.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.Characters
  alias BezgelorProtocol.{CreatureView, Customization, PacketReader, StarterCharacters}
  alias BezgelorProtocol.Packets.World.{ServerEntityVisualUpdate, ServerSpellStart}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, Pets}

  @moduletag timeout: 600_000

  @world 22
  @zone {22, 1}
  # Southern Wilderrun, among its creatures.
  @here {1965.74707, -779.844177, -2344.674316}
  # A quest of Southern Wilderrun.
  @quest 7759
  # A creature's state as a view needs it, in words: a few hundred, whatever its patrol.
  @max_creature_words 1_000
  # The Stalker's Clone (Spell4Base 23337: Creature2 35141), the copy of GitHub #1258, whose only
  # model is the InvisibleMan; its look is its owner's (`Zone.Pets.mimic/2`).
  @clone 35_141
  # The Engineer's Artillerybot, a bot with a model of its own: it copies nothing.
  @bot 42_682
  # The InvisibleMan, the only display of the clone's display group (Creature2DisplayInfo 21780).
  @invisible_man 21_780
  # The client's default limit for a message with no entry in its size table (0x1FFFE, see
  # `BezgelorProtocol.ConnectionLimits`): it drops a message over it.
  @client_message_limit 131_070
  # 32 MB on a 64-bit node, a quarter of a connection's limit.
  @cap_words 4_000_000

  setup_all do
    started =
      if is_nil(GenServer.whereis(Instance.via_tuple(@world, 1))) do
        {:ok, zone} = InstanceSupervisor.start_instance(@world, 1)
        :sys.get_state(zone, 120_000)
        true
      end

    on_exit(fn -> if started, do: InstanceSupervisor.stop_instance(@world, 1) end)

    all = Instance.creatures_in_range(@zone, {0.0, 0.0, 0.0}, 100_000.0, true)
    # (A unit on a route of the client's table may be a ship that never stands still: those are looked at apart.)
    {routed, others} = Enum.split_with(all, & &1.ai.patrol_spline)
    # Which creature walks from point to point is the world's data and changes with it (all of this world's patrols are
    # routes of the client's table now), so the test makes its own: the heaviest of the creatures that stand still, away
    # from the player of these tests, gets a round of its own, as many waypoints as the world's longest patrol had.
    standing = Enum.filter(others, &(stands?(&1) and far?(&1.entity.position, @here)))
    guid = Enum.max_by(standing, &{:erts_debug.flat_size(&1), &1.entity.guid}).entity.guid

    :ok =
      Instance.update_creature(@zone, guid, fn c ->
        %{c | ai: %{c.ai | patrol_enabled: true, wander_enabled: false, patrol_waypoints: long_round(c.entity.position)}}
      end)

    {:ok, all: all, heaviest: Instance.get_creature(@zone, guid), routed: routed}
  end

  setup do
    character_id = 720_000 + System.unique_integer([:positive])
    guid = EntityId.player(character_id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: "Bound",
      level: 35,
      position: @here,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: character_id,
      name: "Bound",
      class: 1,
      race: 1,
      level: 35,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: @world,
      world_zone_id: 1492,
      title: 0
    }

    :ok = Instance.enter(@zone, player, character, self())

    session = %{
      entity_guid: guid,
      world_id: @world,
      instance_id: 1,
      in_world: true,
      character_id: character_id
    }

    {:ok, guid: guid, session: session}
  end

  describe "the creatures a view gets" do
    test "a view sync at the heaviest patrol gets each creature without its waypoints", ctx do
      assert :erts_debug.flat_size(ctx.heaviest) > 10 * @max_creature_words,
             "world 22 should have a long patrol"

      position = ctx.heaviest.entity.position

      {entering, _} =
        CreatureManager.view_diff(@zone, position, 200.0, 220.0, MapSet.new(), MapSet.new(), nil)

      assert Enum.any?(entering, fn {guid, _} -> guid == ctx.heaviest.entity.guid end)
      assert_bounded(Enum.map(entering, &elem(&1, 1)))
    end

    test "a world entry at the heaviest patrol gets each creature without its waypoints", ctx do
      position = ctx.heaviest.entity.position

      creatures =
        CreatureManager.get_creatures_in_range(@zone, position, 200.0, include_dead: true)

      assert Enum.any?(creatures, &(&1.entity.guid == ctx.heaviest.entity.guid))
      assert_bounded(creatures)
    end

    test "a unit on a route of the client's table comes without the route's points", ctx do
      assert Enum.any?(ctx.routed, &(:erts_debug.flat_size(&1) > 10 * @max_creature_words)),
             "world 22 should have a ship on a long route"

      assert_bounded(Enum.map(ctx.routed, &Creatures.view_state/1))

      for unit <- ctx.routed do
        under_way = %{unit | ai: BezgelorCore.AI.under_way(unit.ai, System.monotonic_time(:millisecond) - 5_000)}

        {slim, full} =
          same_millisecond(fn ->
            {CreatureView.packets_for(Creatures.view_state(under_way)), CreatureView.packets_for(under_way)}
          end)

        assert slim == full
        assert Enum.any?(slim, &match?({:server_entity_command, _}, &1))
      end
    end

    test "the packets of a creature's view state are the packets of the creature", ctx do
      creature = ctx.heaviest
      {x, y, z} = creature.entity.position

      patrolling = %{
        creature
        | ai: %{
            creature.ai
            | state: :patrol,
              movement_path: [{x, y, z}, {x + 5.0, y, z}, {x + 5.0, y, z + 5.0}],
              movement_start_time: nil,
              movement_duration: 0
          }
      }

      # In a fight: its target and another player it holds threat against.
      fighting =
        Map.merge(creature, %{
          ai: %{creature.ai | state: :combat},
          announced_target: EntityId.player(1),
          threat_shown: MapSet.new([EntityId.player(1), EntityId.player(2)])
        })

      dummy = Map.put(fighting, :spawn_def, Map.put(creature.spawn_def || %{}, :training_dummy, true))

      # In a staged fight (`Zone.Sparring`), its weapons out.
      resting = %{creature | ai: %{creature.ai | state: :idle}}
      sparring = Map.put(resting, :spar_stance, true)

      riding = %{platform: creature.entity.guid + 1, relative: {1.0, 2.0, 3.0}, yaw: 0.5}

      variants = [
        creature,
        patrolling,
        Map.put(creature, :held_stand, {4, 0}),
        Map.put(creature, :held_stand, {7, 42}),
        Map.put(creature, :mimic, %{race: 1, sex: 0, item_visuals: [], bones: []}),
        %{creature | ai: %{creature.ai | state: :dead}},
        Map.put(creature, :tag, {EntityId.player(1), 0}),
        Map.put(creature, :held_casts, [{:server_spell_start, %ServerSpellStart{caster_id: 1}}]),
        fighting,
        dummy,
        sparring,
        # A unit that rides a platform (the Caretaker on the drop ship) and one a script holds in a pose.
        Map.put(creature, :spawn_def, Map.put(creature.spawn_def || %{}, :riding, riding)),
        Map.put(creature, :held_stand, {7, 157})
      ]

      # (each of the last two is told differently, so a field the view state leaves out shows below)
      for told <- Enum.take(variants, -2) do
        {more, plain} =
          same_millisecond(fn ->
            {CreatureView.packets_for(told), CreatureView.packets_for(creature)}
          end)

        assert more != plain
      end

      # (the same for the fight: who it targets, who else it holds threat against, a dummy that takes no stance; and a staged one)
      for {told, other} <- [
            {fighting, Map.delete(fighting, :announced_target)},
            {fighting, Map.delete(fighting, :threat_shown)},
            {fighting, dummy},
            {sparring, resting}
          ] do
        {more, plain} = same_millisecond(fn -> {CreatureView.packets_for(told), CreatureView.packets_for(other)} end)
        assert more != plain
      end

      # (one given back out of the Void has the stance in what the zone adds: told once, as for any late viewer)
      stances = fn c -> Enum.count(CreatureView.packets_for(c), &(elem(&1, 0) == :server_entity_stat_update_integer)) end
      now = System.monotonic_time(:millisecond)
      given_back = Map.put(fighting, :catch_up, BezgelorWorld.Zone.CreatureCombat.catch_up(fighting, now))
      assert stances.(given_back) == stances.(fighting)

      for variant <- variants do
        {slim, full} =
          same_millisecond(fn ->
            {CreatureView.packets_for(Creatures.view_state(variant)),
             CreatureView.packets_for(variant)}
          end)

        assert slim == full
      end
    end
  end

  describe "a pet that wears its owner's look" do
    test "a copy's look is the owner's, from the character the database holds" do
      {character, mimic} = owner_look()

      # The record the copy is made for: a creature with nothing to show of its own.
      assert {:ok, %{id: @clone, display_group_id: group}} = Store.get(:creatures, @clone)

      assert {:ok, %{entries: [[@invisible_man, _weight]]}} =
               Store.get(:creature_display_groups, group)

      assert mimic.race == character.race and mimic.sex == character.sex

      # The owner's body and gear visuals, each within the fields the packets carry it in
      # (ServerEntityVisualUpdate: slot 7 bits, display 15, colour set 14, dye 32).
      assert length(mimic.item_visuals) >= 6

      for {slot, display, colour, dye} <- mimic.item_visuals do
        assert slot in 0..127 and display in 0..32_767 and colour in 0..16_383
        assert is_integer(dye) and dye in 0..0xFFFFFFFF
      end

      # ...and its face, as many sliders as the client's creation asked for (46 to 48 a character).
      assert length(mimic.bones) >= 40
      assert Enum.all?(mimic.bones, &is_float/1)

      # A bot has a model of its own, so it takes no look.
      assert Pets.mimic(@bot, %{character: character}) == nil
    end

    test "its packets are those of its view state, and the look is what they add", ctx do
      {_character, mimic} = owner_look()
      pet = Map.put(ctx.heaviest, :mimic, mimic)

      {slim, full, plain} =
        same_millisecond(fn ->
          {CreatureView.packets_for(Creatures.view_state(pet)), CreatureView.packets_for(pet),
           CreatureView.packets_for(ctx.heaviest)}
        end)

      assert slim == full
      # (the look is told, so the create alone is not all a late viewer gets)
      assert full != plain

      # Right after the create, as a player's own look is: the owner's race, sex and visuals, then
      # its face bones.
      assert [
               {:server_entity_create, _},
               {:server_entity_visual_update, visual},
               {:server_entity_bone_update, bones} | _
             ] = full

      assert {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(visual))

      assert {update.unit_id, update.race, update.sex, update.display_info} ==
               {ctx.heaviest.entity.guid, mimic.race, mimic.sex, 0}

      assert update.item_visuals == mimic.item_visuals

      assert {:ok, unit_id, reader} = PacketReader.read_uint32(PacketReader.new(bones))
      assert {:ok, count, reader} = PacketReader.read_uint32(reader)
      assert unit_id == ctx.heaviest.entity.guid
      assert {:ok, read_bones} = read_floats(reader, count, [])
      assert read_bones == mimic.bones
    end

    test "a real look stays within the bound, and each packet within one message", ctx do
      {_character, mimic} = owner_look()

      # The creatures a view sync here sends, each with the copy's look attached.
      {entering, _} =
        CreatureManager.view_diff(
          @zone,
          ctx.heaviest.entity.position,
          200.0,
          220.0,
          MapSet.new(),
          MapSet.new(),
          nil
        )

      with_look =
        for {_guid, creature} <- entering,
            do: Map.put(Creatures.view_state(creature), :mimic, mimic)

      assert with_look != []
      words = Enum.map(with_look, &:erts_debug.flat_size/1)

      IO.puts(
        "a pet with its owner's look (#{length(mimic.bones)} bones, " <>
          "#{length(mimic.item_visuals)} visuals): largest view state #{Enum.max(words)} words, " <>
          "of #{@max_creature_words}"
      )

      assert_bounded(with_look)

      sizes =
        for creature <- with_look,
            {_opcode, data} <- CreatureView.packets_for(creature),
            do: byte_size(data)

      largest = Enum.max(sizes, fn -> 0 end)
      IO.puts("its largest packet: #{largest} bytes, of #{@client_message_limit}")

      assert largest < @client_message_limit,
             "a pet's packet is #{largest} bytes; the client drops one over #{@client_message_limit}"
    end
  end

  describe "a creature that has been in play" do
    # What a creature's state collects while it is played (auras with their casters, a script's context,
    # a death record, threat, effects on its entity): none of it is read by the packets of its view (#2551).
    defp played(creature) do
      caster = %{creature | auras: Enum.to_list(1..50), scripts: %{ctx: Enum.to_list(1..2_000)}}

      deep =
        Enum.reduce(1..8, caster, fn _, acc ->
          %{creature | auras: [%{caster: acc, id: 1}], pvp: acc}
        end)

      deep
      |> Map.put(:script_flags, %{big: Enum.to_list(1..5_000)})
      |> Map.put(:loot, %{items: Enum.to_list(1..1_000)})
      |> Map.put(:death, %{killers: Enum.to_list(1..1_000)})
      |> Map.put(:player_views, %{1 => Enum.to_list(1..1_000)})
      |> Map.update!(:entity, &%{&1 | active_effects: %{1 => Enum.to_list(1..2_000)}})
      |> Map.update!(:ai, fn ai ->
        %{
          ai
          | threat_table: Map.new(1..500, &{&1, &1 * 1.0}),
            combat_participants: MapSet.new(1..500)
        }
      end)
    end

    test "its view state stays small whatever its state holds", ctx do
      creature = Map.merge(%{auras: nil, scripts: nil, pvp: nil}, ctx.heaviest)
      bloated = played(creature)

      assert :erts_debug.flat_size(bloated) > 100_000
      assert_bounded([Creatures.view_state(bloated)])
    end

    test "its packets are those of the creature before it was played, on world 22", ctx do
      for creature <- Enum.take_every(ctx.all, 7) do
        creature = Map.merge(%{auras: nil, scripts: nil, pvp: nil}, creature)

        {slim, plain} =
          same_millisecond(fn ->
            {CreatureView.packets_for(Creatures.view_state(played(creature))),
             CreatureView.packets_for(creature)}
          end)

        assert slim == plain
      end
    end
  end

  describe "Thayd (world 51)" do
    test "its creatures' packets are those of their view states, and a template is small", ctx do
      started =
        if is_nil(GenServer.whereis(Instance.via_tuple(51, 1))) do
          {:ok, zone} = InstanceSupervisor.start_instance(51, 1)
          :sys.get_state(zone, 120_000)
          true
        end

      try do
        thayd = Instance.creatures_in_range({51, 1}, {0.0, 0.0, 0.0}, 100_000.0, true)
        assert length(thayd) > 1_000

        for creature <- Enum.take_every(thayd, 7) do
          {slim, plain} =
            same_millisecond(fn ->
              {CreatureView.packets_for(Creatures.view_state(creature)),
               CreatureView.packets_for(creature)}
            end)

          assert slim == plain
        end

        # (`view_state/1` keeps the template whole: a few dozen words.)
        largest = Enum.max(Enum.map(thayd ++ ctx.all, &:erts_debug.flat_size(&1.template)))
        IO.puts("largest template, worlds 22 and 51: #{largest} words")
        assert largest < 200
      after
        if started, do: InstanceSupervisor.stop_instance(51, 1)
      end
    end
  end

  describe "a unit looked up by a handler" do
    test "get_unit/2 is small, with what the handlers read", ctx do
      guid = ctx.heaviest.entity.guid
      before = Instance.get_creature(@zone, guid)
      # (The zone is shared by the module's tests: the creature is put back as it was.)
      on_exit(fn -> Instance.update_creature(@zone, guid, fn _ -> before end) end)
      bloat = &played(Map.merge(%{auras: nil, scripts: nil, pvp: nil}, &1))
      :ok = Instance.update_creature(@zone, guid, bloat)

      unit = Instance.get_unit(@zone, guid)
      full = Instance.get_creature(@zone, guid)

      assert :erts_debug.flat_size(full) > 100_000
      assert :erts_debug.flat_size(unit) < @max_creature_words

      assert unit.entity.position == full.entity.position
      assert unit.entity.creature_id == full.entity.creature_id
      assert unit.spawn_def[:entity_type] == full.spawn_def[:entity_type]
      assert unit.ai.state == full.ai.state
      assert BezgelorCore.AI.targetable?(unit.ai) == BezgelorCore.AI.targetable?(full.ai)
      assert Map.get(unit, :despawned) == Map.get(full, :despawned, false)
      assert Instance.get_unit(@zone, 0) == nil
    end
  end

  describe "in a process capped at 32 MB" do
    # (The functions capture only what they use: a closure's variables are copied into the process.)
    test "/c guess from Southern Wilderrun finishes", %{guid: guid} do
      capped(fn ->
        {:ok, snap} = Instance.command_snapshot(@zone, guid, nil)
        BezgelorWorld.Guess.lines(snap)
      end)
    end

    test "/c why for a Southern Wilderrun quest finishes, the creature index not yet built",
         %{session: session} do
      :persistent_term.erase({BezgelorWorld.TeleportShortcuts, :creatures})
      capped(fn -> BezgelorWorld.Why.Chat.quest_answer(session, @quest, nil) end)
    end

    test "a view sync at the densest place finishes", %{all: all} do
      position = densest(all)

      capped(fn ->
        CreatureManager.view_diff(@zone, position, 200.0, 220.0, MapSet.new(), MapSet.new(), nil)
      end)
    end
  end

  # A creature that has its place and stays there.
  defp stands?(%{ai: ai, spawn_def: spawn_def}),
    do: ai.state == :idle and ai.patrol_waypoints == [] and (spawn_def[:entity_type] || 0) == 0

  # Farther off than a player's view reaches.
  defp far?({x, _, z}, {px, _, pz}), do: (x - px) * (x - px) + (z - pz) * (z - pz) > 1_000_000.0

  # 1,500 waypoints round `{x, y, z}`, with a pause at each corner.
  defp long_round({x, y, z}) do
    [{x + 5.0, y, z}, {x + 5.0, y, z + 5.0}, {x, y, z + 5.0}, {x, y, z}]
    |> Enum.map(&%{position: &1, pause_ms: 1_000})
    |> Stream.cycle()
    |> Enum.take(1_500)
  end

  # The packets carry the entity clock (`BezgelorCore.EntityClock`, milliseconds): both within one.
  defp same_millisecond(fun, tries \\ 50) do
    before = BezgelorCore.EntityClock.now()
    result = fun.()

    if BezgelorCore.EntityClock.now() == before or tries == 0,
      do: result,
      else: same_millisecond(fun, tries - 1)
  end

  defp assert_bounded(creatures) do
    sizes = Enum.map(creatures, &:erts_debug.flat_size/1)
    largest = Enum.max(sizes, fn -> 0 end)

    assert largest < @max_creature_words,
           "a creature's view state is #{largest} words (#{length(sizes)} creatures, #{Enum.sum(sizes)} in all)"
  end

  # A character as the database holds one: the look its creation gives it (the client's labels,
  # values, visuals and bone sliders for its race and sex), and the copy the clone of @clone takes
  # of it (`Zone.Pets.mimic/2`).
  defp owner_look(race \\ 3, sex \\ 0) do
    account = create_account("look")
    {labels, values, bones} = StarterCharacters.appearance(race, sex, 167)
    visuals = Customization.visuals(race, sex, 167, labels, values)

    {:ok, character} =
      Characters.create_character(
        account.id,
        character_attrs(%{race: race, sex: sex, class: 5}),
        %{labels: labels, values: values, bones: bones, visuals: visuals}
      )

    {character, Pets.mimic(@clone, %{character: character})}
  end

  defp read_floats(_reader, 0, acc), do: {:ok, Enum.reverse(acc)}

  defp read_floats(reader, count, acc) do
    with {:ok, value, reader} <- PacketReader.read_float32(reader),
         do: read_floats(reader, count - 1, [value | acc])
  end

  # Runs `fun` in a process that the VM kills past @cap_words, as it kills a connection past its limit.
  defp capped(fun) do
    parent = self()

    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:max_heap_size, %{size: @cap_words, kill: true, error_logger: false})
        send(parent, {:done, self(), fun.()})
      end)

    receive do
      {:done, ^pid, _result} ->
        assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000

      {:DOWN, ^ref, :process, ^pid, reason} ->
        flunk(
          "the capped process ended with #{inspect(reason)} (killed past #{@cap_words} words)"
        )
    after
      120_000 -> flunk("the capped process did not finish")
    end
  end

  # The creature position with the most creatures within 200 m, from a sample.
  defp densest(all) do
    all
    |> Enum.take_every(50)
    |> Enum.map(& &1.entity.position)
    |> Enum.max_by(fn {x, _, z} ->
      Enum.count(all, fn %{entity: %{position: {ox, _, oz}}} ->
        (ox - x) * (ox - x) + (oz - z) * (oz - z) < 40_000.0
      end)
    end)
  end
end
