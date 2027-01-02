defmodule BezgelorWorld.Zone.PetsTest do
  @moduledoc """
  `BezgelorWorld.Zone.Pets.summon/3` in a zone's state, with the client's tables: which
  pets a summon replaces and where the new ones stand.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Entity
  alias BezgelorProtocol.MapEntry
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{Creatures, Pets}

  @owner 0x2000_0001
  # Spectral Swarm tier 2: 55666 casts 55674 three times (Phantom, Creature2 52772).
  @swarm_summon 55674
  @phantom 52772
  # Artillerybot (Exile).
  @artillerybot_summon 42814
  @artillerybot 59846
  # Bruiser Bot (Exile), the second bot.
  @bruiser_summon 42894
  @bruiser 59848
  # The Geist of tier 8 (Esper).
  @geist_summon 55895
  @geist 52852

  defp state do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }
  end

  defp summon(state, spell4_id, creature_id, cast_root) do
    # The client's rows: the Phantoms last 10 s, a bot's SummonPet row has no duration.
    duration = if spell4_id in [@artillerybot_summon, @bruiser_summon], do: 0, else: 10_000
    spec = %{effect: %{dataBits00: creature_id, durationTime: duration}, spell4_id: spell4_id}
    spec = if cast_root, do: Map.put(spec, :cast_root, cast_root), else: spec
    Pets.summon(state, @owner, spec)
  end

  defp pets(state), do: state.player_info[@owner].pets

  defp positions(state),
    do: for({guid, _} <- pets(state), do: state.zone_creatures.creatures[guid].entity.position)

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  test "the three Phantoms of one Spectral Swarm cast all stay, side by side" do
    state =
      Enum.reduce(1..3, state(), fn _, state -> summon(state, @swarm_summon, @phantom, 77) end)

    assert map_size(pets(state)) == 3
    assert Enum.all?(Map.keys(pets(state)), &Map.has_key?(state.zone_creatures.creatures, &1))

    [a, b, c] = positions(state)
    assert Enum.min([distance(a, b), distance(a, c), distance(b, c)]) >= 1.5
    # All behind the owner (facing yaw 0 is -z: behind is +z), within a few metres.
    for {_, _, z} = p <- [a, b, c],
        do: assert(z > 100.0 and distance(p, {100.0, 0.0, 100.0}) < 4.0)
  end

  test "another Spectral Swarm cast replaces the three Phantoms of the last one" do
    state =
      Enum.reduce(1..3, state(), fn _, state -> summon(state, @swarm_summon, @phantom, 77) end)

    old = Map.keys(pets(state))

    state =
      Enum.reduce(1..3, state, fn _, state -> summon(state, @swarm_summon, @phantom, 78) end)

    assert map_size(pets(state)) == 3
    assert Enum.all?(pets(state), fn {_, pet} -> pet.cast_root == 78 end)
    refute Enum.any?(old, &Map.has_key?(state.zone_creatures.creatures, &1))
  end

  test "an Artillerybot summoned again replaces the first, and the owner's list holds only the new one" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [first] = Map.keys(pets(state))
    state = summon(state, @artillerybot_summon, @artillerybot, 2)

    assert [second] = Map.keys(pets(state))
    assert second != first
    refute Map.has_key?(state.zone_creatures.creatures, first)
  end

  # The packets Pets sent the owner (state's connection is the test process).
  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, opcode, bin}} -> [{opcode, bin} | sent()]
    after
      0 -> []
    end
  end

  # The owner's bar, stance, spawn and despawn packets in `packets`, in the order sent.
  defp told(packets \\ sent()) do
    for {opcode, bin} <- packets,
        opcode in [
          :server_show_action_bar,
          :server_pet_stance_changed,
          :server_pet_spawned,
          :server_pet_despawned
        ] do
      r = BezgelorProtocol.PacketReader.new(bin)

      case opcode do
        :server_show_action_bar ->
          {:ok, slot, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
          {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
          {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
          {:bar, slot, set, unit}

        :server_pet_stance_changed ->
          {:ok, unit, r} = BezgelorProtocol.PacketReader.read_bits(r, 32)
          {:ok, stance, _} = BezgelorProtocol.PacketReader.read_bits(r, 5)
          {:stance, unit, stance}

        _ ->
          {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
          {if(opcode == :server_pet_spawned, do: :spawned, else: :despawned), unit}
      end
    end
  end

  # An Artillerybot, then a Bruiser Bot; the packets of the second summon are left unread.
  defp bots do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [first] = Map.keys(pets(state))
    sent()
    state = summon(state, @bruiser_summon, @bruiser, 2)
    [second] = Map.keys(pets(state)) -- [first]
    {state, first, second}
  end

  # Retail's packet order (a contributor's packet logs): the bot bar (299) in slot 1 and the
  # bot's Dismiss bar (499) in slot 2, both naming the pet, its stance, then the spawn.
  test "a bot's summon shows the bot bar and its Dismiss bar, naming the pet, and its stance" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [bot] = Map.keys(pets(state))

    assert told() == [{:bar, 1, 299, bot}, {:bar, 2, 499, bot}, {:stance, bot, 1}, {:spawned, bot}]

    info = state.player_info[@owner]
    assert Enum.map(0..3, &Pets.shown_bar(info, &1)) == [nil, 299, 499, nil]
  end

  test "a second bot gets its Dismiss bar in slot 3, after its stance" do
    {state, first, second} = bots()

    assert told() == [
             {:bar, 1, 299, first},
             {:bar, 2, 499, first},
             {:stance, second, 1},
             {:bar, 3, 499, second},
             {:spawned, second}
           ]

    assert Pets.bar_unit(state.player_info[@owner], 3) == second
  end

  # A unit frame draws the units of the player's cluster (Zone.Pets): the client's key is the cluster id and faction2.
  test "a bot and a Geist are created in the cluster of their owner's own unit, a Phantom in none" do
    # (the faction the summon's state gives the owner, as in `MapEntry`'s own create)
    faction2 = 166
    own = MapEntry.cluster_id(%{id: @owner - 0x2000_0000, class: 2})
    assert own == @owner

    for {summon, creature, cluster} <- [
          {@artillerybot_summon, @artillerybot, own},
          {@bruiser_summon, @bruiser, own},
          {@geist_summon, @geist, own},
          {@swarm_summon, @phantom, 0}
        ] do
      state = summon(state(), summon, creature, 1)
      [guid] = Map.keys(pets(state))
      packet = ServerEntityCreate.from_creature(state.zone_creatures.creatures[guid])
      assert {summon, packet.cluster_id, packet.faction2} == {summon, cluster, faction2}
    end
  end

  test "a Phantom shows no bar and takes no stance" do
    summon(state(), @swarm_summon, @phantom, 77)
    assert [{:spawned, _}] = told()
  end

  test "the last bot leaving hides slots 2 and 3, then the pet, then slot 1" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [bot] = Map.keys(pets(state))
    sent()

    state = Pets.dismiss_all(state, @owner)
    gone = sent()
    assert told(gone) == [{:bar, 2, 0, 0}, {:bar, 3, 0, 0}, {:despawned, bot}, {:bar, 1, 0, 0}]
    assert pets(state) == %{}
    assert Pets.shown_bar(state.player_info[@owner], 1) == nil

    # The summon cast's listed effect goes with its pet (the client counts the bot active by it).
    remove = BezgelorProtocol.Packets.World.ServerSpellBuffRemove

    {:ok, w} =
      remove.write(
        %{__struct__: remove, server_unique_id: 1, targets: [@owner]},
        BezgelorProtocol.PacketWriter.new()
      )

    assert {remove.opcode(), BezgelorProtocol.PacketWriter.to_binary(w)} in gone
  end

  test "a bot replaced hides the bars and shows them again for the new one" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [old] = Map.keys(pets(state))
    sent()
    state = summon(state, @artillerybot_summon, @artillerybot, 2)
    [new] = Map.keys(pets(state))

    assert told() == [
             {:bar, 2, 0, 0},
             {:bar, 3, 0, 0},
             {:despawned, old},
             {:bar, 1, 0, 0},
             {:bar, 1, 299, new},
             {:bar, 2, 499, new},
             {:stance, new, 1},
             {:spawned, new}
           ]
  end

  # 499's one button is type 11 object 2: the Dismiss of the bot its bar names.
  test "Dismiss in slot 3 removes only the second bot" do
    {state, first, second} = bots()
    sent()

    state = Pets.order(state, @owner, {:button, 3, 0}, 0)
    assert Map.keys(pets(state)) == [first]
    assert told() == [{:bar, 3, 0, 0}, {:despawned, second}]
  end

  test "Dismiss in slot 2 removes only the first bot; the bot bar then names the second" do
    {state, first, second} = bots()
    sent()

    state = Pets.order(state, @owner, {:button, 2, 0}, 0)
    assert Map.keys(pets(state)) == [second]
    assert told() == [{:bar, 2, 0, 0}, {:despawned, first}, {:bar, 1, 299, second}]

    # The next bot takes the slot that was left.
    state = summon(state, @artillerybot_summon, @artillerybot, 3)
    [new] = Map.keys(pets(state)) -- [second]
    assert Pets.bar_unit(state.player_info[@owner], 2) == new
    assert Pets.bar_unit(state.player_info[@owner], 3) == second
  end

  # 299's buttons are type 12 with objects 0, 1, 2 (attack, stop, despawn) and, 4th, Go To.
  test "the bot bar's buttons give their object's command to every bot" do
    {state, _first, _second} = bots()
    {state, foe} = with_foe(state)

    state = Pets.order(state, @owner, {:button, 1, 0}, 0)
    assert Enum.map(Map.values(pets(state)), & &1.attack) == [foe, foe]

    state = Pets.order(state, @owner, {:button, 1, 1}, 0)

    assert Enum.all?(
             Map.values(pets(state)),
             &(&1.attack == nil and is_map_key(&1.hold_off, foe))
           )

    # The 4th button is a spell (Zone.Instance.bar_button/3), not a pet command; nothing is
    # shown in slot 4, and button 11 is empty.
    for order <- [{:button, 1, 3}, {:button, 4, 0}, {:button, 1, 11}, {:button, 1, 4000}],
        do: assert(Pets.order(state, @owner, order, 0) == state)

    state = Pets.order(state, @owner, {:button, 1, 2}, 0)
    assert pets(state) == %{}
  end

  test "an ActionBarSet aura's bar in a pet mini bar slot comes back when the bot goes" do
    aura = %{cast_key: {@owner, 9}, spell4_id: 38_745, action_bar: %{shortcut_set: 2, set_id: 1}}
    state = put_in(state().player_info[@owner][:auras], %{1 => aura})
    state = summon(state, @artillerybot_summon, @artillerybot, 3)
    sent()

    Pets.order(state, @owner, {:command, 2}, 0)
    assert {:bar, 2, 1, @owner} in told()
  end

  test "a stance order sets the bots' stance and tells the client; an unknown stance is ignored" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [{guid, %{stance: 1}}] = Map.to_list(pets(state))
    sent()

    state = Pets.order(state, @owner, {:stance, 0, 16}, 0)
    assert [%{stance: 16}] = Map.values(pets(state))
    changed = BezgelorProtocol.Packets.World.ServerPetStanceChanged

    {:ok, w} =
      changed.write(
        %{__struct__: changed, pet_unit_id: guid, stance: 16},
        BezgelorProtocol.PacketWriter.new()
      )

    assert sent() == [{changed.opcode(), BezgelorProtocol.PacketWriter.to_binary(w)}]

    state = Pets.order(state, @owner, {:stance, 0, 3}, 0)
    assert [%{stance: 16}] = Map.values(pets(state))
    assert sent() == []
  end

  # The client's list of pets, kept as its handlers keep it (WildStar64.exe 0x1403c08d0 spawned, 0x1403c0a80 stance changed,
  # 0x1403c09b0 despawned), and what Pet_GetStance(0) then answers (0x14050a130): the stance of the pet with the lowest unit
  # id. The stock bar writes that on its label at each of these messages but the last.
  defp label(packets, listed \\ %{}) do
    listed =
      Enum.reduce(packets, listed, fn {opcode, bin}, listed ->
        r = BezgelorProtocol.PacketReader.new(bin)

        case opcode do
          :server_pet_spawned ->
            {:ok, pet, r} = BezgelorProtocol.PacketReader.read_bits(r, 32)
            {:ok, _spell, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
            {:ok, _valid, r} = BezgelorProtocol.PacketReader.read_bits(r, 5)
            {:ok, stance, _} = BezgelorProtocol.PacketReader.read_bits(r, 5)
            Map.put_new(listed, pet, stance)

          :server_pet_stance_changed ->
            {:ok, pet, r} = BezgelorProtocol.PacketReader.read_bits(r, 32)
            {:ok, stance, _} = BezgelorProtocol.PacketReader.read_bits(r, 5)
            if is_map_key(listed, pet), do: %{listed | pet => stance}, else: listed

          :server_pet_despawned ->
            {:ok, pet, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
            Map.delete(listed, pet)

          _ ->
            listed
        end
      end)

    {listed |> Enum.min() |> elem(1), listed}
  end

  # The Scientist's scanbot (`Zone.PathHooks.request_scanbot/3`), with a bot's Creature2.
  defp scanbot(state),
    do:
      Pets.summon(state, @owner, %{
        effect: %{dataBits00: @bruiser, durationTime: 0, passive: true},
        spell4_id: 0
      })

  # GitHub #4078: "the stance display still says Assist".
  test "the pet bar's label shows the bots' stance with a scanbot out, whichever came first" do
    for {what, summon_both} <- [
          {"the scanbot first",
           &(&1 |> scanbot() |> summon(@artillerybot_summon, @artillerybot, 1))},
          {"the bot first", &(&1 |> summon(@artillerybot_summon, @artillerybot, 1) |> scanbot())}
        ] do
      state = summon_both.(state())
      {stance, listed} = label(sent())
      assert stance == 1

      # Aggressive, Passive.
      state = Pets.order(state, @owner, {:stance, 0, 16}, 0)
      {stance, listed} = label(sent(), listed)
      assert stance == 16, "#{what}: the label stayed behind"
      state = Pets.order(state, @owner, {:stance, 0, 4}, 0)
      {stance, listed} = label(sent(), listed)
      assert stance == 4, "#{what}: the label shows another stance"

      # A new bot comes in Assist, and the label says so.
      state = summon(state, @artillerybot_summon, @artillerybot, 2)
      {stance, listed} = label(sent(), listed)
      assert stance == 1, "#{what}: the label kept the last bot's stance"

      # The scanbot called again while the bot is Passive.
      state = Pets.order(state, @owner, {:stance, 0, 4}, 0)
      state = state |> Pets.dismiss_spell(@owner, 0) |> scanbot()
      {stance, _listed} = label(sent(), listed)
      assert stance == 4, "#{what}: the label shows another stance"
      # It takes no stance of its own.
      assert [%{stance: 1}] = for({_, %{passive: true} = pet} <- pets(state), do: pet)
    end
  end

  test "the bots' orders: attack takes the owner's target, stop drops it, go to holds a spot" do
    {state, foe} = state() |> summon(@artillerybot_summon, @artillerybot, 1) |> with_foe()
    sent()

    state = Pets.order(state, @owner, {:command, 0}, 0)
    assert [%{attack: ^foe}] = Map.values(pets(state))

    # Stop: the order goes, and the owner's current target is left alone.
    state = Pets.order(state, @owner, {:command, 1}, 0)
    assert [%{attack: nil, spot: nil, hold_off: %{^foe => _}}] = Map.values(pets(state))

    state = Pets.order(state, @owner, {:go_to, {110.0, 0.0, 100.0}}, 0)
    assert [%{attack: nil, spot: {110.0, 0.0, 100.0}}] = Map.values(pets(state))

    # The bot bar's 4th button is Go To Location, a spell the server casts on the press.
    assert {6, 41_693} = BezgelorData.Store.action_bar_shortcut(299, 3)
  end

  test "a bot's stance picks what it attacks when the owner has no target" do
    {state, foe} = state() |> summon(@artillerybot_summon, @artillerybot, 1) |> with_foe()
    state = put_in(state.player_info[@owner][:target], nil)
    now = System.monotonic_time(:millisecond)

    attacks = fn state ->
      Enum.reduce(0..12, {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, now + n * 250)
        {state, acc ++ for({_pet, %{target_id: ^foe}} <- casts, do: foe)}
      end)
      |> elem(1)
    end

    # Assist (the default) and Passive wait for a target; Aggressive takes the nearest foe (15 m).
    assert attacks.(state) == []
    assert attacks.(Pets.order(state, @owner, {:stance, 0, 4}, now)) == []
    assert attacks.(Pets.order(state, @owner, {:stance, 0, 16}, now)) != []
  end

  test "a Defensive bot attacks only what fights its owner, and looks no further than 30 m for it" do
    {state, foe} = state() |> summon(@artillerybot_summon, @artillerybot, 1) |> with_foe()
    state = put_in(state.player_info[@owner][:target], nil)
    now = System.monotonic_time(:millisecond)
    state = Pets.order(state, @owner, {:stance, 0, 8}, now)

    attacks = fn state ->
      Enum.reduce(0..40, {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, now + n * 250)
        {state, acc ++ for({_pet, %{target_id: ^foe}} <- casts, do: foe)}
      end)
      |> elem(1)
    end

    fights = fn state, who ->
      update_in(state.zone_creatures, &Creatures.enter_combat(&1, foe, who, now))
    end

    away = fn state ->
      put_in(state.zone_creatures.creatures[foe].entity.position, {100.0, 0.0, 70.0})
    end

    assert attacks.(state) == []
    targeted = put_in(state.player_info[@owner][:target], foe)
    assert attacks.(targeted) == [], "it attacked its owner's target, which fights nobody"
    assert attacks.(fights.(targeted, @owner + 1)) == [], "it attacked what fights another player"
    assert attacks.(fights.(away.(state), @owner)) == [], "it ran 32 m to a fight"
    assert attacks.(fights.(state, @owner)) != []
  end

  # A live event's plug takes its raised ground away from under them (docs/design/live-events.md, "The city
  # plugs"); only a player's fall is ever counted.
  test "a bot comes down to its owner when the ground under both goes, and is not hurt" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)
    [guid] = Map.keys(pets(state))
    bot = fn state -> state.zone_creatures.creatures[guid].entity end
    before = bot.(state)
    now = System.monotonic_time(:millisecond)

    state = put_in(state.entities[@owner].position, {100.0, -17.0, 100.0})
    state = Enum.reduce(0..40, state, fn n, state -> elem(Pets.tick(state, now + n * 250), 0) end)

    pet = state.zone_creatures.creatures[guid]
    {_, y, _} = BezgelorWorld.Zone.CreatureCombat.current_position(pet, now + 10_000)
    assert abs(y + 17.0) <= 5.0, "it is still at #{y}"
    assert bot.(state).health == before.health and before.health > 0
  end

  test "no order or stance makes a bot attack a gathering node" do
    state = summon(state(), @artillerybot_summon, @artillerybot, 1)

    # An iron node 4 m in front of the owner, the owner's target.
    {{:ok, node}, zone_creatures} =
      Creatures.spawn_dynamic(state.zone_creatures, %{
        creature_id: 18_563,
        position: [100.0, 0.0, 96.0],
        faction1: 281,
        faction2: 281,
        stat_overrides: [%{stat_id: 10, value: 10.0}]
      })

    zone_creatures =
      update_in(zone_creatures.creatures[node].spawn_def, &Map.put(&1, :entity_type, 5))

    state = %{state | zone_creatures: zone_creatures}
    state = put_in(state.player_info[@owner][:target], node)
    now = System.monotonic_time(:millisecond)

    ordered = Pets.order(state, @owner, {:command, 0}, now)
    assert Enum.all?(Map.values(pets(ordered)), &(Map.get(&1, :attack) == nil))

    # (hurt, as an object an Assist bot would help with)
    state = update_in(state.zone_creatures.creatures[node].entity, &%{&1 | health: 1, max_health: 100})

    for stance <- [1, 2, 8, 16] do
      state = Pets.order(state, @owner, {:stance, 0, stance}, now)

      casts =
        Enum.reduce(0..12, {state, []}, fn n, {state, acc} ->
          {state, casts} = Pets.tick(state, now + n * 250)
          {state, acc ++ casts}
        end)
        |> elem(1)

      assert casts == [], "stance #{stance} attacked the node"
    end
  end

  # A hostile creature 4 m in front of the owner (a Phantom reaches 25 m), the owner's target.
  defp with_foe(state) do
    {{:ok, foe}, zone_creatures} =
      Creatures.spawn_dynamic(state.zone_creatures, %{
        creature_id: 2,
        position: [100.0, 0.0, 96.0],
        faction1: 281,
        faction2: 281,
        stat_overrides: [%{stat_id: 10, value: 20.0}]
      })

    state = %{state | zone_creatures: zone_creatures}
    {put_in(state.player_info[@owner][:target], foe), foe}
  end

  defp swarm(state, cast_root \\ 77),
    do:
      Enum.reduce(1..3, state, fn _, state ->
        summon(state, @swarm_summon, @phantom, cast_root)
      end)

  test "the pets of one cast take turns: Spectral Swarm's Phantoms by thirds, a bot at once" do
    assert Enum.map(0..2, &Pets.swing_phase(@swarm_summon, &1)) == [0.0, 1 / 3, 2 / 3]
    # Tier 1 (36200 casts 33353 three times).
    assert Pets.swing_phase(33353, 2) == 2 / 3
    assert Pets.swing_phase(@artillerybot_summon, 0) == 0.0
  end

  # In game (retest r19, N2): "they appear in a line and animate together so they don't act like
  # three different creatures". Summoned on one tick, all three swung on the same ticks for their
  # whole life, each starting the same attack animation at the same moment.
  test "the three Phantoms of one cast never swing on the same tick, and each keeps swinging" do
    {state, foe} = state() |> swarm() |> with_foe()
    phantoms = Map.keys(pets(state))
    start = System.monotonic_time(:millisecond)

    # 7.5 s of zone ticks (250 ms), inside their 10 s.
    {_state, per_tick} =
      Enum.reduce(0..30, {state, []}, fn n, {state, acc} ->
        {state, casts} = Pets.tick(state, start + n * 250)
        {state, [for({pet, %{target_id: ^foe}} <- casts, do: pet) | acc]}
      end)

    assert Enum.all?(per_tick, &(length(&1) <= 1)),
           "swung together: #{inspect(Enum.reverse(per_tick))}"

    swings = per_tick |> List.flatten() |> Enum.frequencies()

    for pet <- phantoms,
        do: assert(Map.get(swings, pet, 0) >= 2, "#{pet} swung #{Map.get(swings, pet, 0)} times")
  end

  test "each Phantom standing in reach turns to face its target" do
    {state, foe} = state() |> swarm() |> with_foe()
    phantoms = Map.keys(pets(state))
    # This process is the owner's connection, so a viewer of the Phantoms.
    {state, _casts} = Pets.tick(state, System.monotonic_time(:millisecond))
    first = turns()
    assert Enum.sort(for({pet, ^foe} <- first, do: pet)) == Enum.sort(phantoms)

    # Once per target: the next tick sends no turn.
    {_state, _casts} = Pets.tick(state, System.monotonic_time(:millisecond) + 250)
    assert turns() == []

    for pet <- phantoms, do: BezgelorWorld.CreatureViewers.remove(pet, self())
  end

  # The {unit, faced unit} turns sent to this process so far.
  defp turns do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        %{guid: guid, commands: commands} =
          BezgelorWorld.Test.SpellPacketDecode.entity_command(data)

        for({:face_unit, unit} <- commands, do: {guid, unit}) ++ turns()
    after
      0 -> []
    end
  end

  test "a pet arrives facing its owner's way" do
    state = put_in(state().entities[@owner].rotation, {1.2, 0.0, 0.0})
    state = summon(state, @artillerybot_summon, @artillerybot, 1)
    [guid] = Map.keys(pets(state))

    assert {yaw, _, _} = state.zone_creatures.creatures[guid].entity.rotation
    assert_in_delta yaw, 1.2, 1.0e-6
  end

  # Owner's report (vm1, Stormtalon's Lair): "I summoned two bots and they're effectively merged
  # rather than running separately." The Artillerybot and the Bruiser Bot are summoned by two
  # spells, so each was the first of its spell: both stood on the one spot behind the owner and
  # chased the owner's one position, on the same path, for as long as they lived.
  describe "two bots of one Engineer" do
    defp spot_of(state, guid, now),
      do: BezgelorWorld.Zone.CreatureCombat.current_position(state.zone_creatures.creatures[guid], now)

    test "are two entities that arrive apart" do
      {state, first, second} = bots()

      assert first != second
      assert Map.has_key?(state.zone_creatures.creatures, first)
      assert Map.has_key?(state.zone_creatures.creatures, second)
      [a, b] = positions(state)
      assert distance(a, b) >= 1.5
      for p <- [a, b], do: assert(distance(p, {100.0, 0.0, 100.0}) < 5.0)
    end

    test "follow the owner side by side, not on one path" do
      {state, first, second} = bots()
      now = System.monotonic_time(:millisecond)
      # The owner runs 20 m ahead (facing yaw 0 is -z).
      state = put_in(state.entities[@owner].position, {100.0, 0.0, 80.0})

      {state, _} =
        Enum.reduce(0..24, {state, []}, fn n, {state, _} -> Pets.tick(state, now + n * 250) end)

      later = now + 24 * 250 + 5_000
      a = spot_of(state, first, later)
      b = spot_of(state, second, later)
      # Both came after the owner, and they are not one on top of the other.
      for p <- [a, b], do: assert(distance(p, {100.0, 0.0, 80.0}) < 6.0)
      assert distance(a, b) >= 1.5, "bots at #{inspect(a)} and #{inspect(b)}"
    end

    test "go to the Go To point side by side" do
      {state, first, second} = bots()
      state = Pets.order(state, @owner, {:go_to, {120.0, 0.0, 100.0}}, 0)

      a = pets(state)[first].spot
      b = pets(state)[second].spot
      assert distance(a, b) >= 1.5
      for p <- [a, b], do: assert(distance(p, {120.0, 0.0, 100.0}) < 4.0)
    end

    test "take their own stance, and dismissing one leaves the other at its post" do
      {state, first, second} = bots()
      sent()

      state = Pets.order(state, @owner, {:stance, second, 4}, 0)
      assert pets(state)[first].stance == 1
      assert pets(state)[second].stance == 4

      state = Pets.order(state, @owner, {:button, 2, 0}, 0)
      assert Map.keys(pets(state)) == [second]
      assert pets(state)[second].stance == 4
      assert Map.has_key?(state.zone_creatures.creatures, second)
    end
  end

  test "a summon from no cast (the scanbot's) replaces the pet of its spell" do
    state = summon(state(), @artillerybot_summon, @artillerybot, nil)
    state = summon(state, @artillerybot_summon, @artillerybot, nil)

    assert map_size(pets(state)) == 1
    assert [guid] = Map.keys(pets(state))
    assert Map.has_key?(state.zone_creatures.creatures, guid)
  end
end
