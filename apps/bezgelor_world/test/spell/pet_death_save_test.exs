defmodule BezgelorWorld.Spell.PetDeathSaveTest do
  @moduledoc """
  A death save (DelayDeath, Spell4Effects type 121, modes 0 and 1) that a healer put on a player's pet goes off as a
  player's does: the blow leaves the pet 1 health, the save's spell heals it, and "Recently Saved" stops the next one. A
  pet's death looked at its on-death effects (mode 2) alone, so the pet died with Mending Probes on. Retail's logs have
  Phantoms and a Companion at 1 health and the heals of Mending Probes (docs/design/designed-values.md).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, Pets}

  @moduletag timeout: 120_000

  @at {1000.0, 10.0, 1000.0}
  @delay_death_entry 10

  @probes 60_177
  @infusion 49_737
  @recently_saved 77_637
  @marker_row 203_048
  @bot_self_destruct 60_615
  @bot_explosion 57_470
  @phantom_bite 55_690
  @phantom_explosion 55_715

  # {name, its summon, the owner's class}
  @bot {"an Artillerybot", 42_814, 2}
  @geist {"a Geist", 55_895, 3}
  @phantom {"a Phantom", 55_673, 3}
  @pets [@bot, @geist, @phantom]

  # {name, spell, the healer's class, hold in ms}
  @saves [{"Mending Probes", @probes, 4, 250}, {"Astral Infusion", @infusion, 7, 2_000}]

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp pets(zone, owner),
    do: zone_state(zone).player_info[owner] |> Map.get(:pets, %{}) |> Map.keys() |> Enum.sort()

  defp auras(zone, guid), do: Map.values((creature(zone, guid) || %{})[:auras] || %{})

  defp holds?(zone, guid, spell4_id),
    do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell4_id))

  defp saves?(zone, guid),
    do: Enum.any?(auras(zone, guid), &match?(%{delay_death: %{mode: mode}} when mode != 2, &1))

  defp health(zone, guid), do: creature(zone, guid).entity.health

  defp dead?(zone, guid),
    do: match?(nil, creature(zone, guid)) or creature(zone, guid).ai.state == :dead

  defp blow(zone, guid, attacker), do: Instance.damage_creature(zone, guid, attacker, 10_000_000)

  # A pet, its owner, and a healer 5 m off whose client is shown the pet.
  defp pet_and_healer(zone, id, {_name, summon, owner_class}, healer_class) do
    owner =
      enter_player(zone, id,
        class: owner_class,
        level: 50,
        health: 100_000,
        position: ahead(@at, 0.0, 5.0)
      )

    Instance.cast_spell(zone, owner, %{spell4_id: summon, target_id: owner, user_initiated: false})

    pet = eventually(fn -> List.first(pets(zone, owner)) end)
    # (a spell its summon casts on it)
    Process.sleep(300)

    {entity, character, conn} =
      entrant(id + 1, class: healer_class, level: 50, health: 10_000, position: @at)

    :ok = Instance.enter(zone, entity, character, conn)
    :ok = CreatureViewers.add(pet, conn)
    on_exit(fn -> CreatureViewers.remove_all(conn) end)
    # (Astral Infusion saves its Spellslinger too, unless they were saved not long ago)
    cast(zone, entity.guid, {:spell4, @recently_saved}, entity.guid)
    Process.sleep(200)
    %{pet: pet, owner: owner, healer: entity.guid}
  end

  defp save(zone, healer, spell4_id, pet) do
    cast(zone, healer, {:spell4, spell4_id}, pet)
    eventually(fn -> saves?(zone, pet) end, 2_000, "no save was put on the pet")
    flush_sent()
  end

  defp pet_casts({world_id, instance} = zone, pet, spell4_id, target) do
    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:creature_delayed_cast, pet,
       %{spell4_id: spell4_id, target_id: target, user_initiated: false}}
    )

    eventually(fn -> Enum.any?(auras(zone, pet), &match?(%{delay_death: %{mode: 2}}, &1)) end)
  end

  defp started(packets),
    do: for({:server_spell_start, bin} <- packets, do: SpellPacketDecode.start(bin).spell4_id)

  # The spells that the DelayDeath entries of the combat log name.
  defp logged(packets) do
    for {:server_combat_log, <<_::2, @delay_death_entry::6, _::binary>> = bin} <- packets do
      {:ok, _type, r} = PacketReader.read_bits(PacketReader.new(bin), 6)
      {:ok, _holder, r} = PacketReader.read_uint32(r)
      {:ok, _target, r} = PacketReader.read_uint32(r)
      {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
      spell4_id
    end
  end

  defp healths(packets, pet),
    do:
      for(
        {:server_entity_health_update, <<^pet::little-32, health::little-32, _::binary>>} <-
          packets,
        do: health
      )

  # What the spells' results show on the pet: the rows, with their time left and the heal.
  defp effects(packets, pet) do
    for {:server_spell_go, bin} <- packets,
        %{unit_id: ^pet, effects: effects} <- SpellPacketDecode.go(bin).targets,
        effect <- effects,
        do: effect
  end

  for {{pet_name, _, _} = pet, i} <- Enum.with_index(@pets),
      {{save, spell4_id, class, hold}, j} <- Enum.with_index(@saves) do
    test "#{save} saves #{pet_name} once, and not again under Recently Saved", %{zone: zone} do
      id = 7_910_000 + unquote(i) * 100 + unquote(j) * 10

      %{pet: pet, healer: healer} =
        pet_and_healer(zone, id, unquote(Macro.escape(pet)), unquote(class))

      save(zone, healer, unquote(spell4_id), pet)

      assert {:ok, _, _} = blow(zone, pet, healer)
      assert health(zone, pet) == 1, "the blow did not leave the pet 1 health"
      # A second blow in the hold.
      blow(zone, pet, healer)
      refute dead?(zone, pet), "a blow in the hold killed it"

      # (the heal of Mending Probes lands some 0.2 s after the blow, as in retail's logs)
      packets = collect(700, id + 1)
      assert logged(packets) == [unquote(spell4_id)], "told of #{inspect(logged(packets))}"
      assert hd(healths(packets, pet)) == 1

      assert Enum.any?(
               effects(packets, pet),
               &(&1.spell4_effect_id == @marker_row and &1.time_remaining == 120_000)
             )

      assert Enum.any?(
               effects(packets, pet),
               &match?(%{damage: %{adjusted: heal}} when heal > 0, &1)
             ),
             "no heal was told"

      assert List.last(healths(packets, pet)) > 1

      refute Enum.any?(
               packets,
               &(elem(&1, 0) in [
                   :server_entity_death_state,
                   :server_entity_destroy,
                   :server_pet_despawned
                 ])
             )

      Process.sleep(unquote(hold) + 1_000)
      # A new save does not land on a pet that was saved not long ago, and the next blow kills.
      cast(zone, healer, {:spell4, unquote(spell4_id)}, pet)
      Process.sleep(300)
      refute saves?(zone, pet), "a save was there again under Recently Saved"
      blow(zone, pet, healer)
      assert dead?(zone, pet)
    end
  end

  for {how, i} <- Enum.with_index([:dead, :gone]),
      {{save, spell4_id, class, _}, j} <- Enum.with_index(@saves) do
    test "#{save} saves a Geist with its caster #{how}", %{zone: zone} do
      id = 7_911_000 + unquote(i) * 100 + unquote(j) * 10
      %{pet: pet, healer: healer, owner: owner} = pet_and_healer(zone, id, @geist, unquote(class))
      save(zone, healer, unquote(spell4_id), pet)

      case unquote(how) do
        :dead -> Instance.death_admin(zone, healer, :kill)
        :gone -> Instance.leave(zone, healer)
      end

      blow(zone, pet, owner)
      refute dead?(zone, pet)
      assert eventually(fn -> holds?(zone, pet, @recently_saved) end)
      assert eventually(fn -> health(zone, pet) > 1 end, 1_000, "the save did not heal")
      refute saves?(zone, pet), "the save stayed on"
    end
  end

  test "a bot with Self-Destruct is saved first, and explodes at the next death", %{zone: zone} do
    id = 7_912_000
    %{pet: pet, healer: healer} = pet_and_healer(zone, id, @bot, 4)
    pet_casts(zone, pet, @bot_self_destruct, pet)
    save(zone, healer, @probes, pet)

    blow(zone, pet, healer)
    packets = collect(1_500, id + 1)
    assert logged(packets) == [@probes], "told of #{inspect(logged(packets))}"
    refute @bot_explosion in started(packets), "the bot exploded at a death that was prevented"
    refute dead?(zone, pet)

    blow(zone, pet, healer)
    packets = collect(900, id + 1)
    assert logged(packets) == [@bot_self_destruct], "told of #{inspect(logged(packets))}"
    assert @bot_explosion in started(packets)
    assert dead?(zone, pet)
  end

  # Retail: 22 Phantoms with Mending Probes fell to 1 health with no blow about a second before they went.
  test "a Phantom saved as its life runs out is left 1 health and the heal until its time is up",
       ctx do
    %{zone: zone, world_id: world_id} = ctx
    id = 7_912_100
    %{pet: pet, healer: healer, owner: owner} = pet_and_healer(zone, id, @phantom, 4)
    foe = spawn_creature(world_id, ahead(@at, 0.0, 8.0), health: 50_000_000, level: 50)
    pet_casts(zone, pet, @phantom_bite, foe)
    save(zone, healer, @probes, pet)
    max = creature(zone, pet).entity.max_health

    assert eventually(
             fn -> holds?(zone, pet, @recently_saved) end,
             10_000,
             "no save as its life ran out"
           )

    left =
      eventually(
        fn -> health(zone, pet) > 1 && health(zone, pet) end,
        800,
        "the save did not heal"
      )

    assert left <= max
    refute dead?(zone, pet)

    assert eventually(
             fn -> pet not in pets(zone, owner) end,
             2_500,
             "the Phantom stayed after its time"
           )

    packets = collect(300, id + 1)
    assert 1 in healths(packets, pet)
    assert logged(packets) |> Enum.count(&(&1 == @probes)) == 1
    refute {@phantom_explosion, pet} in casts(packets), "a Phantom that was saved exploded"
  end

  defp casts(packets) do
    for {:server_spell_start, bin} <- packets,
        start = SpellPacketDecode.start(bin),
        do: {start.spell4_id, start.caster_id}
  end

  for {how, i} <- Enum.with_index([:dismissed, :owner_dies, :owner_leaves]),
      {{save, spell4_id, class, _}, j} <- Enum.with_index(@saves) do
    test "a Geist saved by #{save} goes as any does: #{how}", %{zone: {world_id, instance} = zone} do
      id = 7_913_000 + unquote(i) * 100 + unquote(j) * 10
      %{pet: pet, owner: owner, healer: healer} = pet_and_healer(zone, id, @geist, unquote(class))
      save(zone, healer, unquote(spell4_id), pet)
      server = GenServer.whereis(Instance.via_tuple(world_id, instance))

      # In the blow's own moment, before the save's spell has run.
      blow(zone, pet, healer)

      case unquote(how) do
        :dismissed -> :sys.replace_state(server, &Pets.dismiss_all(&1, owner))
        :owner_dies -> Instance.death_admin(zone, owner, :kill)
        :owner_leaves -> Instance.leave(zone, owner)
      end

      assert eventually(fn -> creature(zone, pet) == nil end, 3_000, "the pet stayed")
      Process.sleep(2_300)
      assert GenServer.whereis(Instance.via_tuple(world_id, instance)) == server
      assert creature(zone, pet) == nil
      assert player(zone, healer).health > 0
    end
  end

  test "the same with its healer gone too", %{zone: {world_id, instance} = zone} do
    %{pet: pet, owner: owner, healer: healer} = pet_and_healer(zone, 7_913_900, @geist, 4)
    save(zone, healer, @probes, pet)
    server = GenServer.whereis(Instance.via_tuple(world_id, instance))
    Instance.leave(zone, healer)

    # The blow and the dismissal in one turn of the zone, so the save's spell finds no pet.
    :sys.suspend(server)
    task = Task.async(fn -> blow(zone, pet, owner) end)
    Process.sleep(50)
    left = Task.async(fn -> Instance.leave(zone, owner) end)
    Process.sleep(50)
    :sys.resume(server)
    Task.await(task)
    Task.await(left)

    assert eventually(fn -> creature(zone, pet) == nil end)
    assert GenServer.whereis(Instance.via_tuple(world_id, instance)) == server
  end

  test "a wild creature that holds such a save dies as before", %{zone: zone, world_id: world_id} do
    attacker = enter_player(zone, 7_914_000, class: 4, level: 50, health: 10_000, position: @at)
    mob = spawn_creature(world_id, ahead(@at, 0.0, 5.0), health: 10_000, level: 50)
    %{pet: pet, healer: healer} = pet_and_healer(zone, 7_914_010, @geist, 4)
    save(zone, healer, @probes, pet)
    aura = Enum.find(auras(zone, pet), & &1[:delay_death])

    :ok =
      Instance.update_creature(zone, mob, &Map.put(&1, :auras, %{aura.effect_unique_id => aura}))

    assert saves?(zone, mob)

    assert {:ok, :killed, _} = blow(zone, mob, attacker)
    assert dead?(zone, mob)
  end

  # The button (Tier 8: 51699, with Spell Surge 51718) has no DelayDeath: its Tier 8 is Spell Power. The saves of 51727 and
  # 51736 are of a charged form, which only 51709 casts, and nothing casts that.
  test "Regenerative Pulse from its button heals a pet and puts no save on it", %{zone: zone} do
    for {spell4_id, i} <- [{51_699, 0}, {51_718, 1}] do
      refute Enum.any?(BezgelorData.Store.get_spell4_effects(spell4_id), &(&1.effectType == 121))
      %{pet: pet, healer: healer} = pet_and_healer(zone, 7_915_000 + i * 10, @geist, 7)
      :ok = Instance.update_creature(zone, pet, &put_in(&1.entity.health, 5_000))
      cast(zone, healer, {:spell4, spell4_id}, pet)

      assert eventually(
               fn -> health(zone, pet) > 5_000 end,
               2_000,
               "#{spell4_id} did not heal the pet"
             )

      refute saves?(zone, pet)
      blow(zone, pet, healer)
      assert dead?(zone, pet)
    end
  end
end
