defmodule BezgelorWorld.Combat.AmpBuffsEndTest do
  @moduledoc """
  The lasting buffs an AMP's own spell cast end with the AMP (`Spell.AmpBuffs`), whichever way the player
  takes it out: through the client's packets (`Handler.SpecHandler`) in a real zone instance. Checked each
  time: the buff is off, the property it changed is back, and the client was told both.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Handler.SpecHandler
  alias BezgelorWorld.Spell.{AmpBuffs, PropertyModifiers}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @pos {1000.0, 10.0, 1000.0}

  # An unrelated buff that lasts until removed: the spell of an AMP the player has not taken.
  @control 56_845

  # {class, AMP, the until-removed spells its augment spell casts}, every AMP a player can take that has any
  # (the shared ones under class 1). The data test below reads the same from the client's rows by itself.
  @until_removed [
    {1, 13, [60_819, 60_823]},
    {1, 55, [60_921]},
    {1, 103, [79_967]},
    {1, 158, [60_988]},
    {1, 164, [60_993, 78_220, 78_221]},
    {1, 240, [60_978]},
    {1, 241, [60_980]},
    {1, 242, [60_981]},
    {1, 261, [57_040]},
    {1, 405, [57_224]},
    {1, 406, [62_577]},
    {1, 407, [62_578]},
    {1, 541, [61_312]},
    {1, 613, [56_944]},
    {1, 901, [61_048]},
    {1, 902, [61_049]},
    {1, 903, [61_050]},
    {2, 408, [57_404]},
    {2, 433, [43_313]},
    {2, 567, [57_399]},
    {2, 585, [57_408]},
    {2, 603, [57_315]},
    {2, 617, [43_217]},
    {3, 333, [57_013]},
    {3, 451, [57_746]},
    {3, 494, [78_161]},
    {4, 635, [62_966]},
    {4, 636, [60_799]},
    {4, 654, [60_674]},
    {4, 711, [60_791]},
    {4, 749, [79_284]},
    {4, 765, [60_755]},
    {5, 788, [60_812]},
    {5, 827, [41_141]},
    {5, 863, [79_230]},
    {5, 865, [60_985]},
    {5, 897, [79_269]},
    {5, 904, [61_051]},
    {7, 198, [79_965]},
    {7, 265, [57_139]},
    {7, 278, [57_145, 79_154]},
    {7, 312, [57_779, 87_506]},
    {7, 313, [78_867]},
    {7, 315, [79_151]},
    {7, 499, [78_307]}
  ]

  setup do
    old =
      for key <- [:ability_store, :innate_passives],
          do: {key, Application.fetch_env(:bezgelor_world, key)}

    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      for {key, value} <- old do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    packet_log()
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  # -- the player -----------------------------------------------------------------------------------

  # A level 50 player who has `amps` in action set 0 and `opts[:second]` (none) in set 1. Waits for the spells of
  # `opts[:wait]`: all the AMPs', unless some push others off.
  defp enter(ctx, class, amps, opts \\ []) do
    second = Keyword.get(opts, :second, [])
    id = 7_000_000 + System.unique_integer([:positive])

    state = %{
      ActionSets.new_state()
      | sets: %{
          0 => %{ActionSets.empty_set() | amps: amps},
          1 => %{ActionSets.empty_set() | amps: second}
        },
        unlocked_amps: Enum.uniq(amps ++ second),
        bonus_power: 500
    }

    :ok = Persistence.save(id, state)
    on_exit(fn -> Persistence.reset(id) end)
    Wallet.set_memory(id, 1_000_000_000)

    p = arrive(ctx.zone, id, class, Keyword.get(opts, :wait, amps))
    assert Enum.sort(taken(p)) == Enum.sort(amps)
    put_control(p)
    p
  end

  defp arrive(zone, id, class, amps) do
    guid = enter_player(zone, id, class: class, level: 50, position: @pos, health: 100_000)
    p = %{zone: zone, id: id, guid: guid}

    eventually(
      fn -> Enum.all?(amps, &has?(p, augment(&1))) end,
      5_000,
      "the AMPs' own spells never went on: #{inspect(amps)}"
    )

    p
  end

  defp put_control(p) do
    send(pid(p), {:spec_auras, p.guid, [], [@control]})
    eventually(fn -> has?(p, @control) end, 5_000, "the control buff never went on")
  end

  defp pid(%{zone: {world, instance}}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp info(p), do: zone_state(p.zone).player_info[p.guid]
  defp auras(p), do: Map.values(Map.get(info(p), :auras) || %{})
  defp has?(p, spell), do: Enum.any?(auras(p), &(&1.spell4_id == spell))
  defp cast_ids(p, spell), do: for(a <- auras(p), a.spell4_id == spell, uniq: true, do: a.cast_id)

  defp taken(p) do
    spec = info(p).spec
    spec.sets |> Map.get(spec.active, ActionSets.empty_set()) |> Map.fetch!(:amps)
  end

  defp augment(amp) do
    {:ok, %{spell4IdAugment: spell}} = Amps.get(amp)
    spell
  end

  defp put_info(p, fun),
    do: :sys.replace_state(pid(p), fn state -> update_in(state.player_info[p.guid], fun) end)

  defp set_health(p, share),
    do:
      :ok =
        Instance.update_entity(
          p.zone,
          p.guid,
          &%{&1 | health: max(round(&1.max_health * share), 1)}
        )

  # A shield of 100,000 (property 41: a test character wears none) filled to `share`.
  defp set_shield(p, share) do
    put_info(p, fn info ->
      info
      |> Map.put(:properties, Map.put(Map.get(info, :properties) || %{}, 41, 100_000.0))
      |> Map.put(:shield, trunc(100_000 * share))
    end)
  end

  # A property as the player's auras make it.
  defp property(p, id) do
    default = &Store.unit_property_default/1
    i = info(p)
    PropertyModifiers.apply(i.properties || %{}, auras(p), 50, default)[id] || default.(id)
  end

  # An aura as the zone keeps one, made from the control's: `spell` cast by `caster`. Returns its cast id.
  defp inject(p, spell, caster) do
    id = 900_000_000 + System.unique_integer([:positive])
    some = Enum.find(auras(p), &(&1.spell4_id == @control))

    aura =
      some
      |> Map.merge(%{
        spell4_id: spell,
        caster_guid: caster,
        effect_unique_id: id,
        cast_id: id,
        cast_key: {caster, id},
        persistence: []
      })
      |> Map.delete(:modifier)

    put_info(p, fn info -> put_in(info.auras[id], aura) end)
    id
  end

  # -- the client's packets -------------------------------------------------------------------------

  defp client(p, handler, fields) do
    post(p, handler, fields)
    # The request, then the `:spec_auras` message it sends the zone.
    zone_state(p.zone)
    zone_state(p.zone)
    :ok
  end

  defp respec_only(p, amp), do: post(p, SpecHandler.Respec, [{0, 3}, {2, 3}, {amp, 32}])

  defp post(p, handler, fields) do
    payload =
      fields
      |> Enum.reduce(PacketWriter.new(), fn {value, bits}, w ->
        PacketWriter.write_bits(w, value, bits)
      end)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {world, instance} = p.zone

    {:ok, _} =
      handler.handle(payload, %{
        session_data: %{world_id: world, instance_id: instance, entity_guid: p.guid}
      })

    :ok
  end

  # ClientRespecAmps: action set, type (0 all, 1 a section, 2 one AMP), the section or the AMP.
  defp respec(p, type, value), do: client(p, SpecHandler.Respec, [{0, 3}, {type, 3}, {value, 32}])

  defp commit(p, amps),
    do: client(p, SpecHandler.CommitAmps, [{length(amps), 7}] ++ Enum.map(amps, &{&1, 16}))

  defp set_spec(p, index), do: client(p, SpecHandler.SetSpec, [{index, 3}])

  # What the client was told: the casts whose buffs ended, and the last value of each property.
  defp told(p) do
    packets = collect(200, p.id)

    removed =
      for {op, data} <- packets,
          op in [:server_spell_buff_remove, :server_spell_buff_remove_single] do
        {:ok, cast, _} = PacketReader.read_uint32(PacketReader.new(data))
        cast
      end

    %{
      removed: removed,
      properties:
        for({:server_entity_properties_update, data} <- packets, into: %{}, do: property_of(data))
    }
  end

  defp property_of(data) do
    {:ok, _unit, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, 1, r} = PacketReader.read_bits(r, 8)
    {:ok, property, r} = PacketReader.read_bits(r, 8)
    {:ok, _base, r} = PacketReader.read_float32(r)
    {:ok, value, _} = PacketReader.read_float32(r)
    {property, value}
  end

  # `act` takes `amp` out: its spell and `buff` are off, the client was told of both, the control stays.
  defp assert_ends(p, amp, buff, act) do
    [_ | _] = buff_casts = cast_ids(p, buff)
    amp_casts = cast_ids(p, augment(amp))
    flush_sent()
    act.(p)
    refute amp in taken(p), "the server did not take AMP #{amp} out"
    told = told(p)

    refute has?(p, augment(amp)), "AMP #{amp} is out, its own spell #{augment(amp)} is still on"
    refute has?(p, buff), "AMP #{amp} is out, the buff #{buff} it cast is still on the player"

    assert amp_casts -- told.removed == [],
           "the client was not told that AMP #{amp}'s own spell ended"

    assert buff_casts -- told.removed == [],
           "the client was not told that AMP #{amp}'s buff #{buff} ended"

    assert has?(p, @control), "an unrelated lasting buff went with AMP #{amp}"
    told
  end

  # -- the data -------------------------------------------------------------------------------------

  # Read from the rows here, not through `Spell.AmpBuffs`, the code under test: a Proc (0x0E) casts dataBits01, a Proxy
  # (0x1A, 0x13, 0x60) dataBits00, and a 0x1A row with a tickTime casts dataBits01 at each tick.
  defp cast_by(spell) do
    Enum.flat_map(Store.get_spell4_effects(spell), fn row ->
      case row do
        %{effectType: 0x0E} -> [row[:dataBits01]]
        %{effectType: 0x1A, tickTime: tick} when tick > 0 -> [row[:dataBits00], row[:dataBits01]]
        %{effectType: type} when type in [0x1A, 0x13, 0x60] -> [row[:dataBits00]]
        _ -> []
      end
    end)
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
  end

  defp all_cast(spell, seen \\ []) do
    Enum.reduce(cast_by(spell), seen, fn id, seen ->
      if id in seen, do: seen, else: all_cast(id, [id | seen])
    end)
  end

  # A row with no time and the until-removed flag (0x2), on a spell with no time either (0 or 0xFFFFFFFF).
  defp endless?(spell) do
    {:ok, spell4} = Store.get(:spells, spell)

    spell4[:duration] in [nil, 0, 0xFFFF_FFFF] and
      Enum.any?(
        Store.get_spell4_effects(spell),
        &((&1[:durationTime] || 0) == 0 and rem(div(&1[:flags] || 0, 2), 2) == 1)
      )
  end

  defp timed?(spell),
    do: Enum.any?(Store.get_spell4_effects(spell), &((&1[:durationTime] || 0) > 0))

  # Buffs behind a Proc whose trigger the server does not fire (36 and 93): no player ever has them.
  @never_cast [
    {1, 446, [57_763]},
    {1, 530, [57_454]},
    {1, 913, [61_037]},
    {1, 914, [61_039]},
    {1, 915, [61_040]}
  ]

  test "the table of until-removed buffs is what the client's tables hold" do
    found =
      for class <- [1, 2, 3, 4, 5, 7],
          amp <- Amps.catalog(class),
          amp.classId == class or class == 1,
          amp.spell4IdAugment > 0,
          buffs = amp.spell4IdAugment |> all_cast() |> Enum.filter(&endless?/1) |> Enum.sort(),
          buffs != [],
          do: {class, amp.id, buffs}

    expected = @until_removed ++ @never_cast

    assert found -- expected == [],
           "AMPs with a lasting buff the table lacks: #{inspect(found -- expected, limit: :infinity)}"

    assert expected -- found == [], "AMPs of the table whose buffs the client's rows do not hold"

    for {_class, amp, buffs} <- @never_cast,
        do:
          assert(
            AmpBuffs.ended([augment(amp)], [], []).buffs == [],
            "AMP #{amp} casts one of #{inspect(buffs)} now"
          )
  end

  # The AMPs joining in the same commit are not on the player yet when the ones leaving come off.
  test "a buff that another spell of the loadout casts stays, on the player already or not" do
    # Blood Rush's 40946 and the Eviscerator set's 82519 both cast 79269.
    assert AmpBuffs.ended([40_946], [], []).buffs == [79_269]
    assert AmpBuffs.ended([40_946], [82_519], []) == %{buffs: [], casts: []}
    assert AmpBuffs.ended([40_946], [], [82_519]) == %{buffs: [], casts: []}
    # And one cast by a tick: 59440's.
    assert AmpBuffs.ended([59_440], [], []) == %{buffs: [61_048], casts: [61_048]}
    assert AmpBuffs.ended([59_440], [59_440], []) == %{buffs: [], casts: []}
  end

  # 3399's Proxy row 5628 has dataBits01 3398 and no tickTime: it never ticks, so it casts dataBits00 (31) alone.
  test "dataBits01 of a Proxy that does not tick is no spell it casts" do
    row = Enum.find(Store.get_spell4_effects(3_399), &(&1.id == 5_628))
    assert %{effectType: 0x1A, dataBits00: 31, dataBits01: 3_398} = row
    assert (row[:tickTime] || 0) == 0
    reached = AmpBuffs.reached([3_399])
    assert 31 in reached
    refute 3_398 in reached
  end

  # -- every AMP ------------------------------------------------------------------------------------

  # Each buff is laid on the player as the zone keeps it, whatever its condition: the player's own, and one
  # another player put on. The timed spells the AMP's spell reaches are laid beside them.
  test "each AMP's until-removed buffs end with it, its timed ones and another caster's stay",
       ctx do
    wrong =
      for {class, amp, buffs} <- @until_removed do
        p = enter(ctx, class, [amp])

        # The AMP's own spell comes off by hand first: its procs would give and take the buffs meanwhile
        # (In Flux takes its buff off when the Actuators leave its range). Only the respec acts on what follows.
        put_info(p, fn info ->
          Map.update!(
            info,
            :auras,
            &Map.reject(&1, fn {_, a} -> a.spell4_id in [augment(amp) | buffs] end)
          )
        end)

        timed = Enum.filter(all_cast(augment(amp)), &(not endless?(&1) and timed?(&1)))
        own = Map.new(buffs, &{&1, inject(p, &1, p.guid)})
        theirs = Map.new(buffs, &{&1, inject(p, &1, 4_242)})
        kept = Map.new(timed, &{&1, inject(p, &1, p.guid)})
        flush_sent()
        respec(p, 2, amp)
        refute amp in taken(p)
        told = told(p).removed
        on = MapSet.new(auras(p), & &1.cast_id)
        Instance.leave(p.zone, p.guid)

        [
          for({buff, id} <- own, id in on, do: {:still_on, buff}),
          for({buff, id} <- own, id not in told, do: {:client_not_told, buff}),
          for({buff, id} <- theirs, id not in on, do: {:another_casters_taken, buff}),
          for({spell, id} <- kept, id not in on, do: {:timed_spell_taken, spell})
        ]
        |> List.flatten()
        |> then(&{amp, &1})
      end
      |> Enum.reject(fn {_amp, faults} -> faults == [] end)

    assert wrong == [],
           "#{length(wrong)} of #{length(@until_removed)} AMPs, {AMP, faults}: #{inspect(wrong, limit: :infinity)}"
  end

  # -- each way out, each shape ---------------------------------------------------------------------

  # Boost (904): 59443 casts the Empower 61051 while the shield is at least half; it raises Support Power (36).
  @boost 904
  @boost_buff 61_051
  @support_power 36
  # Brutality Mastery (788): 59298 casts 60812 while health is high.
  @mastery 788
  @mastery_buff 60_812

  defp boosted(ctx, amps) do
    p = enter(ctx, 5, amps)
    before = property(p, @support_power)
    set_shield(p, 0.8)
    eventually(fn -> has?(p, @boost_buff) end, 10_000, "Boost never gave its buff")
    assert property(p, @support_power) > before
    {p, before}
  end

  for way <- [:single, :section, :full, :commit, :switch_set] do
    test "Boost's buff, its Support Power and the client's view of both end: #{way}", ctx do
      {p, before} = boosted(ctx, [@boost])
      {:ok, %{eldanAugmentationCategoryId: section}} = Amps.get(@boost)

      act = fn p ->
        case unquote(way) do
          :single -> respec(p, 2, @boost)
          :section -> respec(p, 1, section)
          :full -> respec(p, 0, 0)
          :commit -> commit(p, [])
          :switch_set -> set_spec(p, 1)
        end
      end

      told = assert_ends(p, @boost, @boost_buff, act)
      assert_in_delta property(p, @support_power), before, 0.001

      assert_in_delta told.properties[@support_power],
                      before,
                      0.001,
                      "the client still shows the buffed Support Power"

      # Its condition still holds: nothing puts it back.
      set_shield(p, 0.6)
      Process.sleep(600)
      refute has?(p, @boost_buff)

      if unquote(way) == :switch_set do
        set_spec(p, 0)
        eventually(fn -> has?(p, @boost_buff) end, 10_000, "the AMP is back and its buff is not")
      end
    end
  end

  test "Energy Pulse (749): a buff whose aura carries an end time ends too", ctx do
    p = enter(ctx, 4, [749])
    set_health(p, 0.15)

    eventually(
      fn -> set_health(p, 0.15) && has?(p, 79_284) end,
      10_000,
      "Energy Pulse never started"
    )

    assert Enum.any?(auras(p), &(&1.spell4_id == 79_284 and is_integer(&1.expires_at))),
           "the end time this test is about is gone"

    assert_ends(p, 749, 79_284, &respec(&1, 2, 749))
  end

  # Its aura's end is 50 days away (a spell duration of 0xFFFFFFFF ms), so it did not count as one already on: each
  # change of health put the buff on again, and the icon went and came back.
  test "Energy Pulse (749): health that goes on changing below 30% puts the buff on once", ctx do
    p = enter(ctx, 4, [749])
    set_health(p, 0.5)
    flush_sent()

    # from the first change on: the buff lands 2 s after its cast
    for n <- 1..30 do
      set_health(p, 0.10 + rem(n, 5) / 100)
      Process.sleep(200)
    end

    assert has?(p, 79_284)
    assert energy_pulse_told(p) == [:start, :go], "the client saw the buff put on or taken off again"

    # Above 30% it goes, and below it comes back.
    set_health(p, 0.9)
    eventually(fn -> not has?(p, 79_284) end, 2_000, "Energy Pulse stayed above 30% health")
    set_health(p, 0.15)
    eventually(fn -> has?(p, 79_284) end, 5_000, "Energy Pulse did not come back below 30% health")
  end

  # What the client was told of Energy Pulse's buff, in order.
  defp energy_pulse_told(p) do
    {told, _} =
      Enum.flat_map_reduce(collect(100, p.id), [], fn
        {:server_spell_start, bin}, casts ->
          start = SpellPacketDecode.start(bin)
          if start.spell4_id == 79_284, do: {[:start], [start.server_unique_id | casts]}, else: {[], casts}

        {op, <<cast::little-32, _::binary>>}, casts
        when op in [:server_spell_go, :server_spell_buff_remove, :server_spell_buff_remove_single, :server_spell_finish] ->
          names = %{server_spell_go: :go, server_spell_finish: :finish}
          {if(cast in casts, do: [Map.get(names, op, :removed)], else: []), casts}

        _, casts ->
          {[], casts}
      end)

    told
  end

  # Shared AMPs whose own spell casts the buff with each tick of a periodic Proxy: 901 to 903 (Support Power, 36,
  # every 250 ms) and 405 to 407 (property 162, every 500 ms), of each series the rank taken last.
  for {ranks, buffs, property} <- [
        {[901, 902, 903], [61_048, 61_049, 61_050], 36},
        {[405, 406, 407], [57_224, 62_577, 62_578], 162}
      ] do
    for {amp, buff} <- Enum.zip(ranks, buffs) do
      test "AMP #{amp}: the buff a periodic Proxy casts ends, with its property #{property}",
           ctx do
        [amp, buff, property] = [unquote(amp), unquote(buff), unquote(property)]
        bare = property(enter(ctx, 5, []), property)
        p = enter(ctx, 5, [amp])
        # The buffs' conditions: a shield that is up (24734), health of at most half (8581).
        set_shield(p, 0.8)
        set_health(p, 0.2)
        eventually(fn -> has?(p, buff) end, 5_000, "AMP #{amp} never gave its buff")
        assert property(p, property) > bare

        told = assert_ends(p, amp, buff, &respec(&1, 2, amp))
        assert_in_delta property(p, property), bare, 0.001

        assert_in_delta told.properties[property],
                        bare,
                        0.001,
                        "the client still shows the buffed property #{property}"

        Process.sleep(1_200)
        refute has?(p, buff), "a tick put AMP #{amp}'s buff back"
      end
    end
  end

  # The zone handles the respec, then a tick that was due, then the removal the respec asked for: the tick's cast
  # is under way by then and would land after it.
  test "AMP 901: a tick due as the AMP leaves does not put its buff back", ctx do
    p = enter(ctx, 5, [901])
    set_shield(p, 0.8)
    eventually(fn -> has?(p, 61_048) end)
    zone = pid(p)
    :sys.suspend(zone)
    respec_only(p, 901)
    send(zone, {:creature_tick, 1_000})
    # Its tick time is long past when the zone goes on.
    Process.sleep(600)
    :sys.resume(zone)
    zone_state(p.zone)
    zone_state(p.zone)
    refute 901 in taken(p)
    Process.sleep(600)
    refute has?(p, 61_048), "a tick that was due put AMP 901's buff back after the respec"
  end

  test "Fortify (164): the buff an intermediate spell cast ends", ctx do
    p = enter(ctx, 1, [164])
    set_shield(p, 0.8)
    tiers = [78_221, 78_220, 60_993]

    buff =
      eventually(fn -> Enum.find(tiers, &has?(p, &1)) end, 10_000, "Fortify never gave a Defense")

    assert_ends(p, 164, buff, &respec(&1, 2, 164))
    refute Enum.any?(tiers, &has?(p, &1))
  end

  test "Tactician (451): the buff ends", ctx do
    p = enter(ctx, 3, [451])
    eventually(fn -> has?(p, 57_746) end, 5_000, "Tactician never gave its buff")
    assert_ends(p, 451, 57_746, &respec(&1, 2, 451))
  end

  test "Tactician (451): out while its 1 s wait runs, the buff does not land afterwards", ctx do
    # The three AMPs that open Tactician's ring, so that the server lets the client commit it again.
    set = [327, 328, 329, 451]
    p = enter(ctx, 3, set)
    refute has?(p, 57_746)

    assert waiting?(p, 77_183),
           "the spell that waits 1 s is not under way: this test checks nothing"

    respec(p, 2, 451)

    refute waiting?(p, 77_183),
           "AMP 451 is out, the cast that will give its buff is still under way"

    Process.sleep(1_500)
    refute has?(p, 57_746), "Tactician's buff landed after the AMP was taken out"

    commit(p, set)
    assert 451 in taken(p)
    eventually(fn -> has?(p, 57_746) end, 5_000, "taken again, Tactician gives no buff")
  end

  defp waiting?(p, spell),
    do: Enum.any?(info(p).caster.pending, fn {_id, cast} -> cast.spell4.id == spell end)

  # Spell Surge's buff casts Power Surge's 78307 too, so the rule leaves it: its own persistence condition, the AMP's
  # spell 56725 (prerequisite 36671), ends it at the zone's next check.
  test "Power Surge (499): the buff ends under a Spell Surge that goes on", ctx do
    p = enter(ctx, 7, [499])
    cast(p.zone, p.guid, {:spell4, 47_439}, p.guid)

    eventually(
      fn -> has?(p, 47_439) and has?(p, 78_307) end,
      5_000,
      "no Power Surge under Spell Surge"
    )

    [buff] = cast_ids(p, 78_307)
    flush_sent()
    respec(p, 2, 499)

    eventually(
      fn -> not has?(p, 78_307) end,
      2_000,
      "AMP 499 is out, its buff 78307 is still on under Spell Surge"
    )

    assert buff in told(p).removed
    assert has?(p, 47_439)
  end

  # -- the ranks of a series ------------------------------------------------------------------------

  # Series whose augment spells share a stack group that holds one at a time, the highest rank: with several ranks
  # taken only the top one's is on the player. {ranks, AMPs that open their ring, a property they change or nil}.
  @ranks_901 [901, 902, 903]
  @ring_901 [844, 845, 846]
  @series [
    {@ranks_901, @ring_901, 36},
    # Empowered Attacks: a hit restores shield.
    {[816, 817, 818], [211, 212], nil},
    # A cooldown modifier; the ring's AMPs are the series 240 to 242.
    {[852, 853, 854], [240, 241, 242], nil}
  ]

  # What the player's own lasting spells are, and the property.
  defp shown(p, property) do
    spells = for a <- auras(p), a.caster_guid == p.guid, uniq: true, do: a.spell4_id
    {Enum.sort(spells), property && Float.round(property(p, property) * 1.0, 3)}
  end

  # `p` ends up as a player who only ever had `amps`.
  defp assert_as_if_only(ctx, p, amps, property) do
    same = enter(ctx, 5, amps, wait: [])
    set_shield(p, 0.8)
    set_shield(same, 0.8)
    Process.sleep(700)
    wanted = shown(same, property)
    Instance.leave(same.zone, same.guid)
    if property == 36 and amps -- @ring_901 != [], do: assert(elem(wanted, 1) > 900.0)

    assert shown(p, property) == wanted,
           "with #{inspect(amps)} left the player has #{inspect(shown(p, property))}, one who only ever took those #{inspect(wanted)}"
  end

  for {ranks, ring, property} <- @series do
    test "series #{inspect(ranks)}: the top rank out by a respec, the next one is back, one after the other",
         ctx do
      {ranks, ring, property} = {unquote(ranks), unquote(ring), unquote(property)}
      p = enter(ctx, 5, ring ++ ranks, wait: [List.last(ranks)])
      set_shield(p, 0.8)

      for {top, left} <- [
            {Enum.at(ranks, 2), Enum.take(ranks, 2)},
            {Enum.at(ranks, 1), Enum.take(ranks, 1)}
          ] do
        flush_sent()
        respec(p, 2, top)

        assert Enum.sort(taken(p)) == Enum.sort(ring ++ left),
               "the server did not take AMP #{top} out"

        assert_as_if_only(ctx, p, ring ++ left, property)
      end
    end
  end

  test "ranks 902 and 903 out by one commit: 901 is back", ctx do
    p = enter(ctx, 5, @ring_901 ++ @ranks_901, wait: [903])
    commit(p, @ring_901 ++ [901])
    assert Enum.sort(taken(p)) == Enum.sort(@ring_901 ++ [901])
    assert_as_if_only(ctx, p, @ring_901 ++ [901], 36)
  end

  test "a switch to an action set with the lower ranks and back", ctx do
    lower = @ring_901 ++ [901, 902]
    all = @ring_901 ++ @ranks_901
    p = enter(ctx, 5, all, second: lower, wait: [903])
    set_spec(p, 1)
    assert Enum.sort(taken(p)) == Enum.sort(lower)
    assert_as_if_only(ctx, p, lower, 36)
    set_spec(p, 0)
    assert_as_if_only(ctx, p, all, 36)
    assert has?(p, augment(903))
  end

  test "a login and another zone with several ranks taken, in any order: the top rank's alone is on",
       ctx do
    for ranks <- [@ranks_901, Enum.reverse(@ranks_901), [902, 903, 901]] do
      p = enter(ctx, 5, @ring_901 ++ ranks, wait: [903])
      set_shield(p, 0.8)
      Process.sleep(600)

      assert Enum.filter([59_440, 59_441, 59_442], &has?(p, &1)) == [59_442],
             "ranks taken as #{inspect(ranks)}"

      assert_in_delta property(p, 36), 927.0, 0.5

      # Another zone after the top rank went: what is taken there is what is on.
      respec(p, 2, 903)
      Instance.leave(p.zone, p.guid)
      {zone, _world} = start_zone()
      there = arrive(zone, p.id, 5, [902])
      put_control(there)
      assert_as_if_only(ctx, there, @ring_901 ++ [901, 902], 36)
    end
  end

  test "nothing is cast again when the AMP that leaves held no other rank off", ctx do
    set_out = fn amps, wait, out, kept ->
      p = enter(ctx, 5, amps, wait: wait)
      casts = Map.new(kept, &{&1, cast_ids(p, augment(&1))})
      assert Enum.all?(casts, fn {_, ids} -> length(ids) == 1 end)
      before = MapSet.new(auras(p), & &1.spell4_id)
      flush_sent()
      respec(p, 2, out)
      refute out in taken(p)

      assert Map.new(kept, &{&1, cast_ids(p, augment(&1))}) == casts,
             "AMP #{out} left and an AMP that stays was cast again"

      starts = for {:server_spell_start, _} = packet <- collect(100, p.id), do: packet
      assert starts == [], "AMP #{out} left and the client was sent a new cast"
      {before, p}
    end

    # Boost beside the series; a lower rank while the top one stays; the top rank's neighbours.
    set_out.(@ring_901 ++ @ranks_901 ++ [@boost], [903, @boost], @boost, [903, 846])
    {before, p} = set_out.([211, 212, 816, 817, 818], [818], 817, [818])
    refute augment(816) in before
    refute has?(p, augment(816)), "a lower rank came back while the top one is still on"
  end

  test "of the loadout's spells of a removed spell's stack group the highest priority comes back" do
    alias BezgelorWorld.Spell.Auras
    # 59440, 59441, 59442: group 1364, one at a time, priorities 100, 200, 300.
    for wanted <- [[59_440, 59_441], [59_441, 59_440]],
        do: assert(Auras.stack_winners([@control | wanted], [59_442]) == [59_441])

    assert Auras.stack_winners([59_440, 59_441], [59_443]) == []
    # The control's group, 2, is no stack group.
    assert Auras.stack_winners([@control, 59_440], [56_846]) == []
  end

  # -- what stays -----------------------------------------------------------------------------------

  # With the AMPs that open the rings the two sit in.
  test "another AMP's buff stays, and so does the stance", ctx do
    {p, _before} = boosted(ctx, [844, 845, 846, @boost, 782, 783, 784, @mastery])
    set_health(p, 0.9)
    eventually(fn -> has?(p, @mastery_buff) end, 10_000, "Brutality Mastery never gave its buff")
    {:ok, class} = Store.get_class(5)
    stance = class.spell4IdInnateAbilityPassive00
    assert has?(p, stance)
    casts = {cast_ids(p, @mastery_buff), cast_ids(p, stance)}

    assert_ends(p, @boost, @boost_buff, &respec(&1, 2, @boost))

    assert {cast_ids(p, @mastery_buff), cast_ids(p, stance)} == casts,
           "Brutality Mastery's buff or the stance went with Boost"
  end

  # Blood Rush (897) and the Eviscerator rune set both hold 79269 while in stealth.
  test "a buff a rune set still on the player casts too stays; without the set it ends", ctx do
    for set? <- [true, false] do
      p = enter(ctx, 5, [897])
      if set?, do: send(pid(p), {:spec_auras, p.guid, [], [82_519]})

      if set?,
        do: eventually(fn -> has?(p, 82_519) end, 5_000, "the rune set's spell never went on")

      cast(p.zone, p.guid, {:spell4, 38_784})
      eventually(fn -> has?(p, 79_269) end, 5_000, "no 79269 in stealth")
      respec(p, 2, 897)
      assert has?(p, 79_269) == set?, "with the rune set: #{set?}, 79269 on: #{not set?}"
    end
  end

  # Acerbic Injection's 62569 and Desperation's 61168: 120 s in which the AMP does not act again.
  test "an AMP's cooldown marker stays, so a respec does not reset it", ctx do
    for {class, amp, marker} <- [{4, 767, 62_569}, {7, 459, 61_168}] do
      assert marker in AmpBuffs.reached([augment(amp)])
      p = enter(ctx, class, [amp])
      cast(p.zone, p.guid, {:spell4, marker}, p.guid)
      eventually(fn -> has?(p, marker) end, 5_000, "no marker #{marker}")
      casts = cast_ids(p, marker)
      respec(p, 2, amp)
      refute has?(p, augment(amp))
      assert cast_ids(p, marker) == casts, "AMP #{amp}'s cooldown #{marker} went with it"
    end
  end
end
