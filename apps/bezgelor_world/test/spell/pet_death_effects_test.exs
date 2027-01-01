defmodule BezgelorWorld.Spell.PetDeathEffectsTest do
  @moduledoc """
  A class pet's on-death effect (DelayDeath, Spell4Effects 121, mode 2) in a real zone:

    * the Engineer's Self-Destruct AMP (400): the bot holds 60615 while its owner has the AMP and
      casts 57470 when it is killed;
    * Spectral Swarm tier 8: a Phantom's bites (55690, 55698) put the effect on it, and it casts
      55715 when it is killed and when its life runs out ("Death Explosion - Despawn", 77094).

  A pet that is dismissed, or whose owner has no such effect, does nothing.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientCommitAmpSpec
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.Instance

  @owner_id 77_391
  @origin {1000.0, 10.0, 1000.0}
  @foe_health 5_000_000
  # Too weak to kill the owner while a test waits: that would dismiss its pets.
  @foe_level 3

  @self_destruct_amp 400
  # The AMP sits in ring 2 of its category; this chain is the 3 power on ring 1 that opens it.
  @amps [581, 582, 583, @self_destruct_amp]
  @self_destruct_armed 60_615
  @self_destruct 57_470
  @artillerybot 42_814
  @repair_bot 42_810

  @swarm_tier_7 55_672
  @swarm_tier_8 55_673
  @death_explosion 55_715

  setup do
    {zone, world_id} = start_zone()
    :ok = Persistence.reset(@owner_id)
    on_exit(fn -> Persistence.reset(@owner_id) end)
    {:ok, zone: zone, world_id: world_id}
  end

  describe "Self-Destruct" do
    setup %{zone: zone} do
      {:ok, owner: enter_player(zone, @owner_id, class: 2, level: 50, health: 100_000)}
    end

    test "a killed bot explodes where it stands, as its owner's damage", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)

      assert %{mode: 2, spell4_id: @self_destruct, hold_ms: 500} =
               armed(zone, bot, @self_destruct_armed)

      near = foe_beside(ctx, bot, 3.0)
      far = foe_beside(ctx, bot, 25.0)
      flush_sent()

      kill(zone, bot, near)
      # It is held while the explosion goes off, and then it dies.
      assert %{entity: %{health: 1}} = creature(zone, bot)
      eventually(fn -> dead?(zone, bot) end, 3_000, "the bot never died")

      assert explosions(@self_destruct) == [bot]
      assert hurt?(zone, near)
      refute hurt?(zone, far)
      assert Map.has_key?(creature(zone, near).ai.threat_table, owner)
    end

    test "the explosion takes the five foes nearest the bot", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)
      foes = for distance <- 1..6, do: foe_beside(ctx, bot, distance / 1)

      kill(zone, bot, hd(foes))
      eventually(fn -> dead?(zone, bot) end, 3_000, "the bot never died")
      assert Enum.map(foes, &hurt?(zone, &1)) == [true, true, true, true, true, false]
    end

    test "hits during the hold neither kill the bot sooner nor set it off again", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)
      foe = foe_beside(ctx, bot, 3.0)
      flush_sent()

      kill(zone, bot, foe)
      kill(zone, bot, foe)
      assert %{entity: %{health: 1}} = creature(zone, bot)
      eventually(fn -> dead?(zone, bot) end, 3_000, "the bot never died")
      assert explosions(@self_destruct) == [bot]
    end

    test "the AMP reaches a bot already out and leaves it with the AMP set", ctx do
      %{zone: zone, owner: owner} = ctx
      bot = summon_bot(zone, owner, @repair_bot)
      refute armed(zone, bot, @self_destruct_armed)

      take_amp(zone, owner)
      assert eventually(fn -> armed(zone, bot, @self_destruct_armed) end)

      Instance.spec_request(zone, owner, {:set_spec, 1})
      eventually(fn -> armed(zone, bot, @self_destruct_armed) == nil end)
      assert pets(zone, owner) == [bot], "the bot went with the AMP set"

      foe = foe_beside(ctx, bot, 3.0)
      flush_sent()
      kill(zone, bot, foe)
      assert dead?(zone, bot)
      assert explosions(@self_destruct) == []
      refute hurt?(zone, foe)
    end

    test "a creature's attack that kills the bot sets it off, and then the bot is gone", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)
      foe = foe_beside(ctx, bot, 3.0, 50)
      one_hit_left(zone, bot)
      flush_sent()

      creature_attack(zone, foe, bot)

      eventually(
        fn -> match?(%{pending_death: %{attacker: ^foe}}, creature(zone, bot)) end,
        3_000,
        "the creature's attack did not bring on the bot's death"
      )

      assert creature(zone, bot).ai.state != :dead
      eventually(fn -> creature(zone, bot) == nil end, 3_000, "the bot never went")
      assert pets(zone, owner) == []
      assert explosions(@self_destruct) == [bot]
      assert hurt?(zone, foe)
    end

    test "a bot whose death is held is not made whole meanwhile", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)
      # Nobody fights the owner: a bot that is only hurt would be whole at the next tick.
      kill(zone, bot, owner)

      for _ <- 1..4 do
        held = creature(zone, bot)
        assert held == nil or held.entity.health == 1
        Process.sleep(100)
      end

      eventually(fn -> creature(zone, bot) == nil end, 3_000, "the bot never went")
    end

    test "a creature's attack on a bot without the AMP kills it at once and harms nothing", ctx do
      %{zone: zone, owner: owner} = ctx
      bot = summon_bot(zone, owner, @artillerybot)
      foe = foe_beside(ctx, bot, 3.0, 50)
      one_hit_left(zone, bot)
      flush_sent()

      creature_attack(zone, foe, bot)
      eventually(fn -> dead?(zone, bot) end, 3_000, "the creature's attack did not kill the bot")
      assert explosions(@self_destruct) == []
      refute hurt?(zone, foe)
    end

    test "Self-Destruct is the only on-death effect the bots carry", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)

      for summon <- [@artillerybot, @repair_bot] do
        assert [{@self_destruct_armed, 24_257}] = BezgelorWorld.Zone.Pets.death_effects(summon)
      end

      bot = summon_bot(zone, owner, @artillerybot)
      on_death = for %{delay_death: %{}} = aura <- auras(zone, bot), do: aura.spell4_id
      assert on_death == [@self_destruct_armed]
    end

    test "a bot killed without the AMP dies at once and harms nothing", ctx do
      %{zone: zone, owner: owner} = ctx
      bot = summon_bot(zone, owner, @artillerybot)
      refute armed(zone, bot, @self_destruct_armed)
      foe = foe_beside(ctx, bot, 3.0)
      flush_sent()

      kill(zone, bot, foe)
      assert dead?(zone, bot)
      assert explosions(@self_destruct) == []
      refute hurt?(zone, foe)
    end

    test "a dismissed bot does not explode", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)
      assert armed(zone, bot, @self_destruct_armed)
      foe = foe_beside(ctx, bot, 3.0)
      flush_sent()

      Instance.pet_order(zone, owner, {:command, 2})
      eventually(fn -> pets(zone, owner) == [] end)
      assert explosions(@self_destruct) == []
      refute hurt?(zone, foe)
    end

    test "a bot dismissed during its hold is gone, with no second death", ctx do
      %{zone: zone, owner: owner} = ctx
      take_amp(zone, owner)
      bot = summon_bot(zone, owner, @artillerybot)
      foe = foe_beside(ctx, bot, 3.0)

      kill(zone, bot, foe)
      Instance.pet_order(zone, owner, {:command, 2})
      eventually(fn -> pets(zone, owner) == [] end)
      Process.sleep(700)
      assert creature(zone, bot) == nil
    end
  end

  describe "Spectral Swarm" do
    setup %{zone: zone} do
      {:ok, owner: enter_player(zone, @owner_id, class: 3, level: 50, health: 100_000)}
    end

    test "tier 8: a killed Phantom explodes once, on the foes round it", ctx do
      %{zone: zone, owner: owner} = ctx
      {[phantom | _], target} = biting_swarm(ctx, @swarm_tier_8)

      eventually(
        fn -> armed_by_bite?(zone, phantom) end,
        5_000,
        "no bite put the effect on the Phantom"
      )

      near = foe_beside(ctx, phantom, 2.0)
      far = foe_beside(ctx, phantom, 15.0)
      flush_sent()

      kill(zone, phantom, target)
      eventually(fn -> dead?(zone, phantom) end, 2_000, "the Phantom never died")

      assert explosions(@death_explosion) == [phantom]
      assert hurt?(zone, near)
      refute hurt?(zone, far)
      assert Map.has_key?(creature(zone, near).ai.threat_table, owner)
    end

    test "tier 8: each Phantom explodes once when its life runs out", ctx do
      %{zone: zone, owner: owner} = ctx
      {phantoms, target} = biting_swarm(ctx, @swarm_tier_8)
      eventually(fn -> Enum.all?(phantoms, &armed_by_bite?(zone, &1)) end)
      # Beside the foe they bite; nothing but an explosion hurts it.
      bystander = foe_beside(ctx, target, 2.0)
      flush_sent()

      eventually(
        fn -> hurt?(zone, bystander) end,
        12_000,
        "no explosion hurt the foe beside them"
      )

      # They die of it before their time is up: dead, and still the owner's until they go.
      eventually(
        fn -> dead_pets(zone, owner) == Enum.sort(phantoms) end,
        2_000,
        "not dead before they went"
      )

      exploded = for {@death_explosion, caster} <- starts(0), do: caster
      assert Enum.sort(exploded) == Enum.sort(phantoms)

      eventually(fn -> pets(zone, owner) == [] end, 3_000, "the Phantoms never went")
      assert Enum.filter(starts(300), fn {_spell, caster} -> caster in phantoms end) == []
    end

    test "tier 8: dead Phantoms neither bite nor chase before they go", ctx do
      %{zone: zone, world_id: world_id, owner: owner} = ctx
      {phantoms, target} = biting_swarm(ctx, @swarm_tier_8)
      eventually(fn -> Enum.all?(phantoms, &armed_by_bite?(zone, &1)) end)
      for phantom <- phantoms, do: kill(zone, phantom, target)

      eventually(
        fn -> dead_pets(zone, owner) == Enum.sort(phantoms) end,
        2_000,
        "the Phantoms never died"
      )

      # What was under way when they died has landed (a bite hits some 340 ms after it starts).
      Process.sleep(600)
      flush_sent()
      health = creature(zone, target).entity.health
      places = places(zone, phantoms)

      # In reach of the foe for longer than a swing.
      cast = Enum.filter(starts(2_500), fn {_spell, caster} -> caster in phantoms end)
      assert dead_pets(zone, owner) == Enum.sort(phantoms), "they went before the check was over"
      assert cast == [], "dead Phantoms cast #{inspect(cast)}"
      assert creature(zone, target).entity.health == health

      # And with a foe to run to (at 15 m a living Phantom does not move for it).
      {x, y, z} = @origin

      Instance.set_target(
        zone,
        owner,
        spawn_creature(world_id, {x + 60.0, y, z}, health: @foe_health)
      )

      Process.sleep(700)
      assert dead_pets(zone, owner) == Enum.sort(phantoms), "they went before the check was over"
      assert places(zone, phantoms) == places, "a dead Phantom moved"

      eventually(fn -> pets(zone, owner) == [] end, 12_000, "the dead Phantoms never went")
    end

    test "tier 8: Phantoms that never bit die at the end of their life and do not explode", ctx do
      %{zone: zone, owner: owner} = ctx
      server_cast(zone, owner, @swarm_tier_8)
      phantoms = eventually(fn -> match?([_, _, _], pets(zone, owner)) && pets(zone, owner) end)
      foe = foe_beside(ctx, hd(phantoms), 2.0)
      flush_sent()

      eventually(
        fn -> dead_pets(zone, owner) == Enum.sort(phantoms) end,
        11_000,
        "the Phantoms did not die before they went"
      )

      # Their owner walks off, and they stay where they fell.
      places = places(zone, phantoms)
      {x, y, z} = @origin
      move(zone, owner, {x, y, z + 15.0})
      Process.sleep(400)
      assert dead_pets(zone, owner) == Enum.sort(phantoms), "they went before the check was over"
      assert places(zone, phantoms) == places, "a dead Phantom moved"

      eventually(fn -> pets(zone, owner) == [] end, 3_000, "the Phantoms never went")
      assert explosions(@death_explosion) == []
      refute hurt?(zone, foe)
    end

    test "tier 8: Phantoms dismissed by their owner's death do not explode", ctx do
      %{zone: zone, owner: owner} = ctx
      {phantoms, _target} = biting_swarm(ctx, @swarm_tier_8)
      eventually(fn -> Enum.all?(phantoms, &armed_by_bite?(zone, &1)) end)
      flush_sent()

      Instance.death_admin(zone, owner, :kill)
      eventually(fn -> pets(zone, owner) == [] end)
      assert explosions(@death_explosion) == []
    end

    test "tier 7: a Phantom has no such effect, killed or run out", ctx do
      %{zone: zone, owner: owner} = ctx
      {[phantom | _], target} = biting_swarm(ctx, @swarm_tier_7)
      Process.sleep(3_000)
      refute armed_by_bite?(zone, phantom)
      flush_sent()

      kill(zone, phantom, target)
      assert dead?(zone, phantom)
      eventually(fn -> pets(zone, owner) == [] end, 12_000)
      assert explosions(@death_explosion) == []
    end
  end

  # -- helpers ------------------------------------------------------------------------------

  defp take_amp(zone, owner) do
    Instance.spec_request(zone, owner, {:commit_amps, %ClientCommitAmpSpec{amps: @amps}})

    eventually(fn ->
      @self_destruct_amp in (zone_state(zone).player_info[owner].spells[:amp_ids] || [])
    end)
  end

  defp summon_bot(zone, owner, summon) do
    server_cast(zone, owner, summon)
    [bot] = eventually(fn -> match?([_], pets(zone, owner)) && pets(zone, owner) end)
    # The cast that arms it, when there is one, follows the summon.
    Process.sleep(300)
    bot
  end

  # The three Phantoms of one cast on a foe 4 m from their owner.
  defp biting_swarm(%{zone: zone, world_id: world_id, owner: owner}, spell4_id) do
    {x, y, z} = @origin
    target = spawn_creature(world_id, {x, y, z - 4.0}, health: @foe_health, level: @foe_level)
    Instance.set_target(zone, owner, target)
    server_cast(zone, owner, spell4_id)
    {eventually(fn -> match?([_, _, _], pets(zone, owner)) && pets(zone, owner) end), target}
  end

  defp server_cast(zone, owner, spell4_id),
    do:
      Instance.cast_spell(zone, owner, %{
        spell4_id: spell4_id,
        target_id: owner,
        user_initiated: false
      })

  defp foe_beside(%{zone: zone, world_id: world_id}, pet, distance, level \\ @foe_level) do
    {x, y, z} = creature(zone, pet).entity.position
    spawn_creature(world_id, {x + distance, y, z}, health: @foe_health, level: level)
  end

  defp pets(zone, owner),
    do: zone_state(zone).player_info[owner] |> Map.get(:pets, %{}) |> Map.keys()

  defp kill(zone, pet, attacker),
    do:
      assert(
        {:ok, _, _} =
          Instance.damage_creature(zone, pet, attacker, creature(zone, pet).entity.health)
      )

  # One hit from death, and it deflects none (33, 101: deflect). Its maximum too: out of combat a bot that has lost
  # health is whole again at the next tick.
  defp one_hit_left(zone, pet) do
    :ok =
      Instance.update_creature(zone, pet, fn c ->
        entity = %{c.entity | health: 1, max_health: 1}
        %{c | entity: Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0})}
      end)
  end

  # `foe` casts its own auto-attack at `pet` through its caster, as a creature's delayed cast does.
  defp creature_attack({world_id, instance_id}, foe, pet) do
    [attack | _] =
      BezgelorWorld.Zone.CreatureCombat.auto_attacks(
        creature({world_id, instance_id}, foe).entity.creature_id
      )

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance_id)),
      {:creature_delayed_cast, foe, %{spell4_id: attack, target_id: pet, user_initiated: false}}
    )
  end

  defp dead?(zone, pet) do
    case creature(zone, pet) do
      nil -> true
      c -> c.ai.state == :dead
    end
  end

  defp hurt?(zone, foe), do: creature(zone, foe).entity.health < @foe_health

  defp armed(zone, pet, spell4_id) do
    Enum.find_value(auras(zone, pet), fn aura ->
      aura.spell4_id == spell4_id && aura[:delay_death]
    end)
  end

  defp armed_by_bite?(zone, phantom),
    do:
      Enum.any?(
        auras(zone, phantom),
        &match?(%{delay_death: %{mode: 2, spell4_id: @death_explosion}}, &1)
      )

  defp auras(zone, pet) do
    case creature(zone, pet) do
      nil -> []
      c -> c |> Map.get(:auras, %{}) |> Map.values()
    end
  end

  # The casters of every ServerSpellStart of `spell4_id` up to a second from now.
  defp explosions(spell4_id), do: for({^spell4_id, caster} <- starts(1_000), do: caster)

  # `{spell, caster}` of every ServerSpellStart up to `ms` from now.
  defp starts(ms),
    do: for({:server_spell_start, data} <- collect(ms, @owner_id), do: start(data))

  # The owner's pets that are dead and not yet dismissed, sorted.
  defp dead_pets(zone, owner) do
    state = zone_state(zone)

    for {guid, _pet} <- Enum.sort(Map.get(state.player_info[owner], :pets, %{})),
        match?(%{ai: %{state: :dead}}, state.zone_creatures.creatures[guid]),
        do: guid
  end

  # Where each pet stands, and the leg it is walking (nil: none).
  defp places(zone, pets) do
    creatures = zone_state(zone).zone_creatures.creatures
    for pet <- pets, do: {creatures[pet].entity.position, creatures[pet][:move]}
  end

  defp start(data) do
    {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell, caster}
  end
end
