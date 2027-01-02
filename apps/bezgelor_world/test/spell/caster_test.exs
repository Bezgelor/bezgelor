defmodule BezgelorWorld.Spell.CasterTest do
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerSpellCastResult, ServerSpellInterrupted1}
  alias BezgelorWorld.Spell.{Auras, Caster}

  # Warrior spells (Spell4Base ids): Kick (instant, 20s cooldown, global cooldown
  # enum 3), Relentless Strikes (instant, global cooldown enum 0, GCD 750 ms).
  @kick 38017
  @relentless_strikes 18309
  @unit %{guid: 0x2000_0001, position: {1.0, 2.0, 3.0}, rotation: {1.5, 0.0, 0.0}}

  defp opcodes(actions), do: Enum.map(actions, fn a -> {elem(a, 0), elem(a, 1)} end)

  defp innate_passives(value) do
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, value)

    on_exit(fn ->
      case previous do
        {:ok, original} -> Application.put_env(:bezgelor_world, :innate_passives, original)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)
  end

  defp encode_result(client_id, spell4, result) do
    {:ok, w} =
      ServerSpellCastResult.write(
        %ServerSpellCastResult{
          client_spell_cast_unique_id: client_id,
          spell4_id: spell4,
          cast_result: result
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(w)
  end

  defp encode_interrupted(cast_id, result) do
    {:ok, w} =
      ServerSpellInterrupted1.write(
        %ServerSpellInterrupted1{server_unique_id: cast_id, cast_result: result},
        PacketWriter.new()
      )

    PacketWriter.to_binary(w)
  end

  # What everyone else who saw the cast start gets when it ends early (bez-s052): the same
  # interrupt naming the caster, with CastResult CasterMovement (0x22).
  defp encode_viewer_interrupted(cast_id, caster_guid) do
    {:ok, w} =
      ServerSpellInterrupted1.write(
        %ServerSpellInterrupted1{server_unique_id: cast_id, cast_result: 0x22, caster_unit_id: caster_guid},
        PacketWriter.new()
      )

    PacketWriter.to_binary(w)
  end

  # The caster's interrupt (unchanged) and the viewers' one.
  defp ended_early(cast_id, result, caster_guid) do
    [
      {:to_caster, :server_spell_interrupted1, encode_interrupted(cast_id, result)},
      {:to_others, :server_spell_interrupted1, encode_viewer_interrupted(cast_id, caster_guid)}
    ]
  end

  test "a cast the player starts notes when; a proc's or a script's, and a refused one, do not" do
    kick = %{spell4_base_id: @kick}
    assert Caster.new().pressed_at == nil

    {caster, _} = Caster.cast(Caster.new(), Map.put(kick, :user_initiated, false), @unit, 1_000)
    assert caster.pressed_at == nil

    {caster, actions} = Caster.cast(Caster.new(), kick, @unit, 2_000)
    assert caster.pressed_at == 2_000

    # (its cooldown runs for 20 s once it has gone off)
    [cast_id] = for {:schedule, _delay, id} <- actions, do: id
    {caster, _} = Caster.execute(caster, cast_id, @unit, 2_000)
    {caster, _} = Caster.cast(caster, kick, @unit, 5_000)
    assert caster.pressed_at == 2_000
  end

  test "running a cast notes its spell for the zone's slow-message log" do
    {caster, [_, {:schedule, _delay, cast_id}]} =
      Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 1_000)

    BezgelorWorld.Zone.SlowMessages.note_spell(nil)
    Process.delete(:zone_slow_spell4_id)
    {_caster, _actions} = Caster.execute(caster, cast_id, @unit, 1_000)

    assert is_integer(BezgelorWorld.Zone.SlowMessages.noted_spell())
  end

  test "an instant cast starts, executes immediately, then goes and starts its cooldown" do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 1_000)

    assert [{:to_all, :server_spell_start, _}, {:schedule, _delay, cast_id}] = actions
    assert Caster.casting?(caster)

    {caster, actions} = Caster.execute(caster, cast_id, @unit, 1_000)

    assert opcodes(actions) == [
             {:to_caster, :server_spell_cooldown_start},
             {:to_all, :server_spell_go},
             # quest SpellSuccess objectives (no unit hit besides the caster)
             {:spell_success, 58591},
             # ServerSpellFinish at once: nothing lasts (#392)
             {:schedule_finish, 0}
           ]

    refute Caster.casting?(caster)
    assert caster.cooldowns == %{58591 => 21_000}
  end

  # The client keeps every spell object in one map keyed by the cast id (client
  # 0x140561c30) and re-uses the object when a ServerSpellStart carries an id it holds,
  # replaying the old spell's visuals on the old caster. Ids must not repeat across
  # casters: two fresh casters (a player and a creature, or one player in two zones)
  # used to both start at 1.
  test "cast ids are unique across casters, and the ServerSpellStart carries the id" do
    ids =
      for _ <- 1..6 do
        {caster, [{:to_all, :server_spell_start, <<id::little-32, _::binary>>}, {:schedule, _, id2}]} =
          Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)

        assert id == id2
        assert Map.keys(caster.pending) == [id]
        assert id in 1..0xFFFF_FFFF
        id
      end

    assert length(Enum.uniq(ids)) == 6
  end

  test "casting during the spell's cooldown is rejected with SpellCooldown" do
    {caster, [_, {:schedule, _delay, id}]} =
      Caster.cast(Caster.new(), %{spell4_base_id: @kick, client_cast_id: 9}, @unit, 0)

    {caster, _} = Caster.execute(caster, id, @unit, 0)

    {_caster, actions} =
      Caster.cast(caster, %{spell4_base_id: @kick, client_cast_id: 10}, @unit, 5_000)

    assert [{:to_caster, :server_spell_cast_result, payload}] = actions
    assert payload == encode_result(10, 58591, 0x0F)

    {_caster, actions} = Caster.cast(caster, %{spell4_base_id: @kick}, @unit, 20_001)
    assert [{:to_all, :server_spell_start, _} | _] = actions
  end

  describe "ranked and shared cooldowns" do
    test "a scripted reset ends both timer types and only reports live timers" do
      caster = %{
        Caster.new()
        | cooldowns: %{10 => 50, 11 => 100},
          cooldown_links: %{11 => 10},
          shared_cooldowns: %{1 => {10, 40}, 2 => {11, 120}}
      }

      assert {reset, [{11, nil}, {11, 2}]} = Caster.reset_cooldowns(caster, 50)
      assert reset.cooldowns == %{}
      assert reset.shared_cooldowns == %{}
      assert reset.cooldown_links == %{}
    end

    test "a personal cooldown follows the ability to another rank without a shared group" do
      {caster, _, now} = execute_cooldown(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)
      request = %{spell4_base_id: @kick, tier: 4, client_cast_id: 2}

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, @unit, 5_000)

      assert payload == encode_result(2, 58_596, 0x0F)
      assert {_, [{:to_all, :server_spell_start, _} | _]} =
               Caster.cast(caster, request, @unit, now + 20_000)
    end

    test "Haunt and Pyrokinetic Flame lock each other for group 229's eight seconds" do
      unit = Map.merge(@unit, %{class: 3, vitals: %{15 => 100.0}, properties: %{5 => 100.0}})
      haunt = %{spell4_base_id: 19_139, tier: 4, client_cast_id: 2}
      flame = %{spell4_base_id: 22_282, tier: 4, client_cast_id: 2}

      for {source, source_spell, personal_ms, next, next_spell} <- [
            {haunt, 55_122, 8_000, flame, 61_121},
            {flame, 61_121, 10_000, haunt, 55_122}
          ] do
        {caster, actions, now} = execute_cooldown(Caster.new(), source, unit, -20_000)

        assert cooldown_entries(actions) ==
                 [{1, source_spell, source_spell, personal_ms}, {2, source_spell, 229, 8_000}]

        assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
                 Caster.cast(caster, next, unit, now + 7_999)

        assert payload == encode_result(2, next_spell, 0x0F)
        assert {_, [{:to_all, :server_spell_start, _} | _]} =
                 Caster.cast(caster, next, unit, now + 8_000)

        if personal_ms > 8_000 do
          assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
                   Caster.cast(caster, %{source | tier: 1}, unit, now + 8_000)

          assert payload == encode_result(2, 36_821, 0x0F)
        end
      end
    end

    test "tagged shared cooldowns use Cooldown Reduction, but an untagged zero row stays zero" do
      unit = Map.put(@unit, :properties, %{136 => 0.5})

      {_caster, actions, _} = execute_cooldown(Caster.new(), %{spell4_base_id: 19_139}, unit, 0)
      assert cooldown_entries(actions) == [{1, 32_943, 32_943, 4_000}, {2, 32_943, 229, 4_000}]

      # Bruiser Bot's Blitz lists group 207, a zero-duration row. Its untagged
      # spell must not impose its 15-second personal cooldown on the summon.
      {caster, actions, _} =
        execute_cooldown(Caster.new(), %{spell4_id: 35_501}, @unit, 0)

      assert cooldown_entries(actions) == [{1, 35_501, 35_501, 15_000}]
      assert caster.shared_cooldowns == %{}
    end

    test "a generated cast does not inherit a player press's shared cooldown restriction" do
      {caster, _, _} = execute_cooldown(Caster.new(), %{spell4_base_id: 19_139}, @unit, 0)
      unit = Map.merge(@unit, %{class: 3, vitals: %{15 => 100.0}, properties: %{5 => 100.0}})
      request = %{spell4_id: 36_821, user_initiated: false}

      assert {_, [{:to_all, :server_spell_start, _} | _]} =
               Caster.cast(caster, request, unit, 1_000)
    end

    defp execute_cooldown(caster, request, unit, now) do
      {caster, actions} = Caster.cast(caster, request, unit, now)
      assert {:schedule, delay, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
      {caster, actions} = Caster.execute(caster, cast_id, unit, now + delay)
      {caster, actions, now + delay}
    end

    defp cooldown_entries(actions) do
      for {:to_caster, :server_spell_cooldown_start, payload} <- actions do
        reader = PacketReader.new(payload)
        assert {:ok, type, reader} = PacketReader.read_bits(reader, 3)
        assert {:ok, spell4, reader} = PacketReader.read_bits(reader, 18)
        assert {:ok, type_id, reader} = PacketReader.read_uint32(reader)
        assert {:ok, ms, _} = PacketReader.read_uint32(reader)
        {type, spell4, type_id, ms}
      end
    end
  end

  describe "cast prerequisites" do
    test "root refuses Urgent Withdrawal without spending a charge" do
      caster = Caster.new()
      id = 34_522
      {:ok, spell} = Store.get(:spells, id)
      assert %{prerequisiteIdCasterCast: 36_006} = Store.get_spell4_casting(id)
      assert Caster.charges_left(caster, spell) == 2

      ready =
        Map.merge(@unit, %{type: :player, class: 2, rotation: {0.0, 0.0, 0.0}, cc_states: []})

      request = %{spell4_id: id, client_cast_id: 1}

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, %{ready | cc_states: [2]}, 0)

      assert payload == encode_result(1, id, 0x97)

      {caster, actions} = Caster.cast(caster, request, ready, 1)
      assert [{:to_all, :server_spell_start, _} | _] = actions
      assert {:schedule, delay, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
      assert Caster.charges_left(caster, spell) == 1

      {_caster, actions} = Caster.execute(caster, cast_id, ready, 1 + delay)
      assert {:forced_move, ready.guid, {1.0, 2.0, 11.0}} in actions
    end

    test "the class escape exceptions allow Stun and Knockdown but not Hold" do
      # Unstoppable Force, Fade Out, Calm, Shatter Impairment, Tactical Retreat and Stim Drone.
      for {id, class} <- [
            {30_568, 1},
            {33_081, 3},
            {41_603, 4},
            {42_803, 2},
            {38_913, 5},
            {39_565, 5}
          ] do
        assert {:ok, %{caster_cc_conditions_id: 11}} = Store.get(:spells, id)
        assert {:ok, %{ccStateMask: 0x0C00_1080}} = Store.get_spell4_cc_conditions(11)
        unit = Map.merge(@unit, %{type: :player, class: class, alive?: true})

        for state <- [0, 8] do
          {_caster, actions} =
            Caster.cast(Caster.new(), %{spell4_id: id}, Map.put(unit, :cc_states, [state]), 0)

          assert [{:to_all, :server_spell_start, _} | _] = actions
        end

        request = %{spell4_id: id, client_cast_id: 1}
        caster = Caster.new()

        assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
                 Caster.cast(caster, request, Map.put(unit, :cc_states, [7]), 0)

        assert payload == encode_result(1, id, 204)
      end
    end

    test "Shatter Impairment can break Stun and Knockdown, and grants an absorb" do
      id = 42_803
      {:ok, spell} = Store.get(:spells, id)

      assert {:ok, %{ccStateMask: _}} =
               Store.get_spell4_cc_conditions(spell.caster_cc_conditions_id)

      for state <- [0, 8] do
        unit =
          Map.merge(@unit, %{
            type: :player,
            class: 2,
            properties: %{35 => 100.0, 36 => 100.0},
            cc_states: [state]
          })

        {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: id}, unit, 0)
        assert [{:to_all, :server_spell_start, _} | _] = actions
        assert {:schedule, delay, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))

        {_caster, actions} = Caster.execute(caster, cast_id, unit, delay)
        guid = unit.guid

        assert {:remove_auras, ^guid, {:cc_mask, mask}, :removed, []} =
                 Enum.find(actions, &match?({:remove_auras, _, _, _, _}, &1))

        assert Bitwise.band(mask, Bitwise.bsl(1, state)) != 0

        assert Enum.any?(actions, fn
                 {:apply_aura, ^guid, %{absorb: amount, duration: 10_000}} -> amount > 0
                 _ -> false
               end)
      end
    end

    test "Breaching Strikes requires the readiness aura its startup passive can grant" do
      caster = Caster.new()
      request = %{spell4_id: 32_353, client_cast_id: 9}
      unit = Map.merge(@unit, %{type: :player, class: 1, auras: []})

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, unit, 0)

      assert payload == encode_result(9, 32_353, 0x97)

      {_caster, actions} = Caster.cast(caster, request, %{unit | auras: [54_378]}, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions

      {_caster, actions} = Caster.cast(caster, Map.put(request, :user_initiated, false), unit, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end

    test "a missing caster readiness aura refuses the cast without building the selected unit" do
      caster = Caster.new()
      request = %{spell4_id: 41_496, client_cast_id: 9, target_id: 77}
      unit = Map.merge(@unit, %{type: :player, class: 4, auras: []})
      world = %{unit: fn 77 -> flunk("unexpected target lookup") end}

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, unit, 0, world)

      assert payload == encode_result(9, 41_496, 0x97)
    end

    test "all Dual Shock ranks require the Multi-Heal aura for player casts" do
      caster = Caster.new()
      unit = Map.merge(@unit, %{type: :player, class: 4, vitals: %{15 => 100}, auras: []})

      for tier <- 1..9 do
        assert {:ok, %{id: spell}} = Store.get_spell4_for_tier(47_807, tier)
        assert %{prerequisiteIdCasterCast: 36_529} = Store.get_spell4_casting(spell)
        request = %{spell4_id: spell, client_cast_id: 9}

        assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
                 Caster.cast(caster, request, unit, 0)

        assert payload == encode_result(9, spell, 0x97)

        assert {_, [{:to_all, :server_spell_start, _} | _]} =
                 Caster.cast(caster, request, %{unit | auras: [59_037]}, 0)

        assert {_, [{:to_all, :server_spell_start, _} | _]} =
                 Caster.cast(caster, Map.put(request, :user_initiated, false), unit, 0)
      end
    end

    test "readiness gates each player-cast rank without gating generated casts" do
      innate_passives(true)

      # Atomic Spear's type-0 slot naming Overdrive is not a readiness alternative.
      for {base, prerequisite, class, other_aura} <- [
            {18_360, 20_897, 1, 42_908},
            {25_673, 23_773, 2, 70_459},
            {26_059, 29_798, 2, 50_150}
          ],
          tier <- 1..9 do
        assert {:ok, %{id: spell}} = Store.get_spell4_for_tier(base, tier)
        assert %{prerequisiteIdCasterCast: ^prerequisite} = Store.get_spell4_casting(spell)

        caster = Caster.new()
        unit = Map.merge(@unit, %{type: :player, class: class, auras: [other_aura]})
        request = %{spell4_id: spell, client_cast_id: 9}

        assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
                 Caster.cast(caster, request, unit, 0)

        assert payload == encode_result(9, spell, 0x97)

        assert {_, [{:to_all, :server_spell_start, _} | _]} =
                 Caster.cast(caster, Map.put(request, :user_initiated, false), unit, 0)
      end
    end

    test "disabling innate passives keeps Atomic Spear, Feedback and Quick Burst available" do
      innate_passives(false)

      for {base, class} <- [{18_360, 1}, {26_059, 2}, {25_673, 2}] do
        unit = Map.merge(@unit, %{type: :player, class: class, auras: []})

        assert {_, [{:to_all, :server_spell_start, _} | _]} =
                 Caster.cast(Caster.new(), %{spell4_base_id: base}, unit, 0)
      end
    end

    test "scripted Metal Maw Prime repair drones cast at full health" do
      spell = 68_529
      unit = Map.merge(@unit, %{type: :creature, health: 1_000, max_health: 1_000})
      request = %{spell4_id: spell, target_id: unit.guid, client_cast_id: 13}

      # The timer can fire before he drops to the player's 60% HP requirement.
      assert %{prerequisiteIdCasterCast: 0} = Store.get_spell4_casting(spell)

      assert {_caster, [{:to_caster, :server_spell_cast_result, _}]} =
               Caster.cast(Caster.new(), request, unit, 0)

      assert {_caster, [{:to_all, :server_spell_start, _} | _]} =
               Caster.cast(Caster.new(), Map.put(request, :user_initiated, false), unit, 0)
    end

    test "Flame Burst is only admitted during its five-second readiness window" do
      caster = Caster.new()
      unit = Map.merge(@unit, %{type: :player, class: 7, action_set: [30_666], auras: []})
      request = %{spell4_base_id: 30_666, client_cast_id: 9}

      for id <- [46_690 | Enum.to_list(53_083..53_090)] do
        assert %{prerequisiteIdCasterCast: 29_143} = Store.get_spell4_casting(id)
      end

      refusal = encode_result(9, 46_690, 0x97)

      assert {^caster, [{:to_caster, :server_spell_cast_result, ^refusal}]} =
               Caster.cast(caster, request, unit, 0)

      {proc_cast, actions} =
        Caster.cast(Caster.new(), %{spell4_id: 69_706, user_initiated: false}, unit, 0)

      assert {:schedule, opens, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
      {_proc_cast, actions} = Caster.execute(proc_cast, cast_id, unit, opens)

      assert {:apply_aura, _, %{spell4_id: 69_706, duration: 5_000} = aura} =
               Enum.find(actions, &match?({:apply_aura, _, _}, &1))

      {auras, _events} = Auras.add(%{}, aura, opens)
      {active, []} = Auras.expire(auras, opens + 4_999)
      ready = %{unit | auras: Enum.map(Map.values(active), & &1.spell4_id)}

      assert {_, [{:to_all, :server_spell_start, _} | _]} =
               Caster.cast(caster, request, ready, opens + 4_999)

      # Use the original caster so the rejection cannot be due to a cooldown.
      {expired, [{:removed, %{spell4_id: 69_706}, :expired}]} = Auras.expire(auras, opens + 5_000)
      closed = %{unit | auras: Enum.map(Map.values(expired), & &1.spell4_id)}

      assert {^caster, [{:to_caster, :server_spell_cast_result, ^refusal}]} =
               Caster.cast(caster, request, closed, opens + 5_000)
    end

    test "Restraint asks its condition of the Esper, not of the selected foe" do
      # Target type 2: the client takes the caster as the primary target (0x14055bdc0).
      caster = Caster.new()
      unit = Map.merge(@unit, %{type: :player, class: 3})
      target = %{guid: 77, type: :creature, position: {2.0, 2.0, 3.0}, auras: []}
      request = %{spell4_id: 32_815, target_id: target.guid, client_cast_id: 11}
      world = %{unit: fn 77 -> target end}
      restrained = %{unit: fn 77 -> %{target | auras: [32_815]} end}

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, Map.put(unit, :auras, [32_815]), 0, world)

      assert payload == encode_result(11, 32_815, 0x119)

      # A foe another Esper holds with Restraint can be selected.
      for world <- [world, restrained] do
        {_caster, actions} = Caster.cast(caster, request, unit, 0, world)
        assert [{:to_all, :server_spell_start, _} | _] = actions
      end
    end

    test "Repair Bot checks the summoner's bot limit when another Engineer is selected" do
      spell = 42_810
      limiter = 56_487
      unit = Map.merge(@unit, %{type: :player, class: 2, live_bot_families: [], aura_stacks: %{}})
      other = %{unit | guid: 77, aura_stacks: %{limiter => 2}}
      request = %{spell4_id: spell, target_id: other.guid}
      world = %{unit: fn 77 -> other end}

      assert %{prerequisiteIdCasterCast: 23_199, prerequisiteIdTargetCast: 23_199} =
               Store.get_spell4_casting(spell)

      {_caster, actions} = Caster.cast(Caster.new(), request, unit, 0, world)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end

    test "a queued Recharge rechecks its Actuator prerequisite before admission" do
      ready = Map.merge(@unit, %{type: :player, class: 4, vitals: %{6 => 1}})
      depleted = %{ready | vitals: %{6 => 0}}
      {caster, _} = Caster.cast(Caster.new(), %{spell4_id: 58_832}, ready, 0)
      finish = Caster.global_cooldown_until(caster)
      request = %{spell4_id: 42_596, client_cast_id: 12}

      assert is_integer(finish) and finish > 0
      {queued, [{:schedule_queued, 1, 0}]} = Caster.cast(caster, request, ready, finish - 1)

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast_queued(queued, 0, depleted, finish)

      assert payload == encode_result(12, 42_596, 0x97)

      {_caster, actions} = Caster.cast_queued(queued, 0, ready, finish)
      assert Enum.any?(actions, &match?({:to_all, :server_spell_start, _}, &1))
    end

    test "base Plasma Wall needs more than 250 Kinetic Energy unless Overdrive is active" do
      caster = Caster.new()
      request = %{spell4_base_id: 23_169, client_cast_id: 13, target_id: 77}
      world = %{unit: fn 77 -> flunk("unexpected waiver target lookup") end}
      unit = Map.merge(@unit, %{type: :player, class: 1})

      for energy <- [249, 250] do
        poor = Map.put(unit, :vitals, %{6 => energy})

        assert {^caster, [{:to_caster, :server_spell_cast_result, _}]} =
                 Caster.cast(caster, request, poor, 0, world)
      end

      for {energy, auras} <- [{251, []}, {249, [42_908]}, {250, [42_908]}, {251, [42_908]}] do
        ready = Map.merge(unit, %{auras: auras, vitals: %{6 => energy}})
        {_caster, actions} = Caster.cast(caster, request, ready, 0, world)
        assert [{:to_all, :server_spell_start, _} | _] = actions
      end

      # The second tier uses an inclusive comparison, unlike the base rank.
      at_threshold = Map.put(unit, :vitals, %{6 => 250})
      {_caster, actions} = Caster.cast(caster, Map.put(request, :tier, 2), at_threshold, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end
  end

  test "spells with global cooldown enum 0 wait for the global cooldown (queued, not rejected)" do
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 0)

    # Pressed 500 ms into the 750 ms global cooldown: queued, woken at its end.
    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 500)
    assert [{:schedule_queued, 250, 0}] = actions
    assert caster.queued[0].spell4_base_id == @relentless_strikes

    # Held key (continuous casting) resends: still one queued cast, no new wake-up.
    {caster, actions} =
      Caster.cast(caster, %{spell4_base_id: @relentless_strikes, client_cast_id: 7}, @unit, 600)

    assert actions == []
    assert caster.queued[0].client_cast_id == 7

    # At the end of the global cooldown the queued press is cast: Relentless
    # Strikes' threshold window is open, so it's the second stage.
    {caster, actions} = Caster.cast_queued(caster, 0, @unit, 750)

    assert [
             {:to_all, :server_spell_start, _},
             {:schedule, _delay, _},
             {:to_caster, :server_spell_threshold_update, _}
           ] = actions

    assert caster.queued == %{}

    # Nothing queued: nothing to do.
    assert {^caster, []} = Caster.cast_queued(caster, 0, @unit, 800)
  end

  describe "GlobalCooldownEnum 3: no global cooldown, whatever the spell's globalCooldownId" do
    # Stance: Onslaught's active (Class spell4IdInnateAbilityActive00, Spell4 46867):
    # globalCooldownId 109 (1500 ms). It refreshes the Warrior's abilities, and the next
    # one is cast at once.
    test "a class innate ability (Stance: Onslaught) starts none; the next ability is cast at once" do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 46_867}, @unit, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions
      assert Caster.global_cooldown_until(caster) == nil

      {caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 100)
      assert [{:to_all, :server_spell_start, _} | _] = actions
      assert Caster.global_cooldown_until(caster) == 850
    end

    # Kick (Spell4 58591): globalCooldownId 1250 ms.
    test "a learned ability (Kick) starts none, and is cast during the abilities' global cooldown" do
      {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 0)
      assert Caster.global_cooldown_until(caster) == 750

      {caster, actions} = Caster.cast(caster, %{spell4_base_id: @kick}, @unit, 100)
      assert [{:to_all, :server_spell_start, _} | _] = actions
      assert Caster.global_cooldown_until(caster) == 750

      {_caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 750)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end

    # A press queued behind the abilities' global cooldown is woken when it ends, not later.
    test "an enum 3 ability cast while a press is queued does not delay the queued press" do
      {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 0)

      {caster, [{:schedule_queued, 250, 0}]} =
        Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 500)

      {caster, actions} = Caster.cast(caster, %{spell4_id: 46_867}, @unit, 600)
      assert [{:to_all, :server_spell_start, _} | _] = actions
      assert Caster.global_cooldown_until(caster) == 750

      {_caster, actions} = Caster.cast_queued(caster, 0, @unit, 750)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end

    # The client starts its global cooldown for enums 0 and 1 (0x14046afc0). Breaching
    # Strikes (Spell4 32353, SpellLevel): enum 1, globalCooldownId 103 = 500 ms.
    test "an enum 1 ability (Breaching Strikes) still starts the abilities' global cooldown" do
      unit = Map.put(@unit, :auras, [54_378])
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 32_353}, unit, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions
      assert Caster.global_cooldown_until(caster) == 500

      {_caster, actions} = Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 100)
      assert [{:schedule_queued, 400, 0}] = actions
    end
  end

  test "a queued cast still blocked when woken is queued again" do
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 0)

    {caster, [{:schedule_queued, 250, 0}]} =
      Caster.cast(caster, %{spell4_base_id: @relentless_strikes}, @unit, 500)

    assert {caster, [{:schedule_queued, 50, 0}]} = Caster.cast_queued(caster, 0, @unit, 700)
    assert caster.queued != %{}
  end

  test "spell cooldowns are still rejected, not queued" do
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)
    [id] = Map.keys(caster.pending)
    {caster, _} = Caster.execute(caster, id, @unit, 0)

    {caster, actions} = Caster.cast(caster, %{spell4_base_id: @kick}, @unit, 5_000)
    assert [{:to_caster, :server_spell_cast_result, payload}] = actions
    assert payload == encode_result(0, 58591, 0x0F)
    assert caster.queued == %{}
  end

  test "an unknown spell is rejected with SpellUnknown" do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: 999_999_999}, @unit, 0)
    assert [{:to_caster, :server_spell_cast_result, _}] = actions
    refute Caster.casting?(caster)
  end

  describe "ClientSideInteraction casts (castMethod 5)" do
    # Spell4 34680 "Depart ... Arkship to Northern Wilds - Yes/No CSI".
    @csi %{spell4_id: 34_680, target_id: 77, user_initiated: false, activate_unit: 77}
    @world %{unit: &__MODULE__.lookup/1}

    def lookup(77),
      do: %{guid: 77, type: :creature, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}

    def lookup(_), do: nil

    test "the cast waits for the client's answer; started then yes executes it and the activation counts" do
      {caster, actions} = Caster.cast(Caster.new(), @csi, @unit, 0)
      assert [{:to_all, :server_spell_start, _}, {:schedule, 120_000, id}] = actions
      assert Caster.casting?(caster)

      player = Map.put(@unit, :type, :player)
      # A yes/no window starts as it opens (3): the cast goes on waiting, within the
      # row's time limit (ClientSideInteraction 356: 60 s) and a 2 s grace.
      {caster, actions} = Caster.client_side_interaction(caster, id, :started, player, 10, @world)
      assert actions == [{:schedule, 62_000, id}]
      assert Caster.casting?(caster)

      {caster, actions} = Caster.client_side_interaction(caster, id, :succeeded, player, 20, @world)
      assert Enum.any?(actions, &match?({:to_all, :server_spell_go, _}, &1))
      assert {:unit_activated, @unit.guid, 77} in actions
      refute Caster.casting?(caster)
      # The timeouts coming later change nothing.
      assert {_, []} = Caster.execute(caster, id, @unit, 62_010)
      assert {_, []} = Caster.execute(caster, id, @unit, 120_000)
    end

    test "no fails it (ClientSideInteractionFail); so does no answer at all" do
      {caster, [_, {:schedule, _, id}]} = Caster.cast(Caster.new(), @csi, @unit, 0)
      {caster, [{:schedule, _, ^id}]} = Caster.client_side_interaction(caster, id, :started, @unit, 10)
      {caster, actions} = Caster.client_side_interaction(caster, id, :failed, @unit, 20)
      assert actions == ended_early(id, 0x92, @unit.guid)
      refute Caster.casting?(caster)

      {caster, [_, {:schedule, _, id}]} = Caster.cast(caster, @csi, @unit, 0)
      {caster, actions} = Caster.execute(caster, id, @unit, 120_000)
      assert actions == ended_early(id, 0x92, @unit.guid)
      refute Caster.casting?(caster)
    end

    test "a window cancelled before it started ends the cast (SpellCancelled) without its effects" do
      {caster, [_, {:schedule, _, id}]} = Caster.cast(Caster.new(), @csi, @unit, 0)
      {caster, actions} = Caster.client_side_interaction(caster, id, :cancelled, @unit, 10, @world)
      assert actions == ended_early(id, 0x06, @unit.guid)
      refute Caster.casting?(caster)
    end

    test "a started interaction ends at its own time limit, not the open window's; a second start changes nothing" do
      {caster, [_, {:schedule, 120_000, id}]} = Caster.cast(Caster.new(), @csi, @unit, 0)
      {caster, [{:schedule, 62_000, ^id}]} = Caster.client_side_interaction(caster, id, :started, @unit, 1_000)
      assert {caster, []} = Caster.client_side_interaction(caster, id, :started, @unit, 5_000)

      # Its timer comes before the limit (a stalled earlier one): still waiting.
      assert {caster, []} = Caster.execute(caster, id, @unit, 62_999)
      assert Caster.casting?(caster)

      {caster, actions} = Caster.execute(caster, id, @unit, 63_000)
      assert actions == ended_early(id, 0x92, @unit.guid)
      refute Caster.casting?(caster)
    end

    # An open window keeps its own rules: the client fails it when the player strays, so the
    # caster's movement doesn't cancel it, even for a Stationary (0x200) spell with a cast time.
    test "movement doesn't cancel an open window, even a Stationary one's" do
      # Spell4 27522 "Restarting Generator CSI #1" (Q4955): 3 s, propertyFlags 0x249.
      generator = %{spell4_id: 27_522, target_id: 77, user_initiated: false, activate_unit: 77}
      assert BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: 27_522})
      {caster, actions} = Caster.cast(Caster.new(), generator, @unit, 0)
      {:schedule, 120_000, id} = List.last(actions)

      assert {caster, []} = Caster.moved(caster)
      {caster, [{:schedule, _, ^id}]} = Caster.client_side_interaction(caster, id, :started, @unit, 10)
      assert {caster, []} = Caster.moved(caster, nil, {2_000, {1.0, 2.0, 3.0}, {6.0, 2.0, 3.0}})
      assert Map.has_key?(caster.pending, id)
    end

    # GitHub #2964. A retail recording (https://www.youtube.com/watch?v=RY8AU5eXZic&t=517): a second press after the
    # global cooldown restarts the window; a third, 0.4 s later, is told "You cannot do that yet" and never comes back.
    test "a press inside the global cooldown is refused while the ability's window is open; one after it restarts it" do
      fetish = %{spell4_id: 34_608, target_id: 0, user_initiated: true, client_cast_id: 7}
      {caster, actions} = Caster.cast(Caster.new(), fetish, @unit, 0)
      {:schedule, 120_000, first} = List.last(actions)
      {caster, _} = Caster.client_side_interaction(caster, first, :started, @unit, 16)

      for at <- [100, 1_499] do
        assert {^caster, [{:to_caster, :server_spell_cast_result, result}]} = Caster.cast(caster, fetish, @unit, at)
        assert result == encode_result(7, 34_608, 0x0E)
      end

      assert caster.queued == %{}
      assert Map.keys(caster.pending) == [first]

      {caster, actions} = Caster.cast(caster, fetish, @unit, 1_700)
      {:schedule, 120_000, second} = List.last(actions)
      assert Enum.any?(actions, &match?({_, :server_spell_start, _}, &1))

      # The client drops its old window as the new one opens, and says so (0): the new one waits on.
      {caster, _} = Caster.client_side_interaction(caster, first, :failed, @unit, 1_710)
      assert Map.keys(caster.pending) == [second]
      {_, actions} = Caster.client_side_interaction(caster, second, :succeeded, @unit, 5_000)
      assert Enum.any?(actions, &match?({_, :server_spell_go, _}, &1))
    end

    # "Dig for Treasure!" (44479, Whitevale 9212): 3.5 s of cast, no global cooldown, and a cooldown of 15 s that starts
    # once its window is answered.
    test "a spell with a cooldown whose own window is open is pressed anew too" do
      dig = %{spell4_id: 44_479, target_id: 0, user_initiated: true, client_cast_id: 7}
      {caster, actions} = Caster.cast(Caster.new(), dig, @unit, 0)
      {:schedule, _, first} = List.last(actions)
      assert %{csi: :waiting} = caster.pending[first]
      {caster, _} = Caster.client_side_interaction(caster, first, :started, @unit, 16)

      {caster, actions} = Caster.cast(caster, dig, @unit, 4_000)
      assert Enum.any?(actions, &match?({_, :server_spell_start, _}, &1))
      assert Enum.any?(caster.pending, fn {id, cast} -> id != first and cast.csi == :waiting end)
    end

    test "with no window of its own open, a press inside the global cooldown is still queued" do
      fetish = %{spell4_id: 34_608, target_id: 0, user_initiated: true}
      {caster, _} = Caster.cast(Caster.new(), %{fetish | spell4_id: 34_610}, @unit, 0)
      {caster, actions} = Caster.cast(caster, fetish, @unit, 500)
      assert [{:schedule_queued, 1_000, _}] = actions
      assert map_size(caster.queued) == 1
    end

    test "another ability pressed inside the global cooldown is still queued while a window is open" do
      fetish = %{spell4_id: 34_608, target_id: 0, user_initiated: true}
      {caster, actions} = Caster.cast(Caster.new(), fetish, @unit, 0)
      {:schedule, 120_000, id} = List.last(actions)

      {caster, actions} = Caster.cast(caster, %{fetish | spell4_id: 34_610}, @unit, 500)
      assert [{:schedule_queued, 1_000, _}] = actions
      assert map_size(caster.queued) == 1
      assert %{csi: :waiting} = caster.pending[id]
    end

    test "Construct the Moodie Fear Fetish (34608, ClientSideInteraction 345): 20 s after its start" do
      # RapidTappingInverse (interactionType 7) starts as it opens; the client fails it
      # itself once the row's duration (20 000 ms) has passed since the start (0x1407799e0).
      fetish = %{spell4_id: 34_608, target_id: 0, user_initiated: true}
      {caster, actions} = Caster.cast(Caster.new(), fetish, @unit, 0)
      {:schedule, 120_000, id} = List.last(actions)

      {caster, [{:schedule, 22_000, ^id}]} = Caster.client_side_interaction(caster, id, :started, @unit, 16)
      assert {caster, []} = Caster.execute(caster, id, @unit, 22_015)
      assert {caster, [{:to_caster, :server_spell_interrupted1, _}, {:to_others, :server_spell_interrupted1, _}]} =
               Caster.execute(caster, id, @unit, 22_016)
      refute Caster.casting?(caster)
    end
  end

  describe "unit activation casts (the Activate effect, 0x07)" do
    @player %{guid: 0x2000_0001, type: :player, position: {1.0, 2.0, 3.0}, rotation: {1.5, 0.0, 0.0}}
    @unit_77 %{guid: 77, entity_type: 10, type: :creature, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}
    @act_world %{unit: &__MODULE__.act_lookup/1}

    def act_lookup(77), do: @unit_77
    def act_lookup(_), do: nil

    defp activation(spell4_id), do: %{spell4_id: spell4_id, target_id: 77, user_initiated: false, activate_unit: 77}

    defp run(spell4_id, now \\ 0) do
      {caster, actions} = Caster.cast(Caster.new(), activation(spell4_id), @player, now)
      {_, _, id} = List.last(actions)
      {caster, id}
    end

    test "an instant activate spell credits the unit when it executes, not when it is cast" do
      # Spell4 1817 "Generic Quest Spell - Instant Activate": one Activate row on the primary target.
      {caster, actions} = Caster.cast(Caster.new(), activation(1817), @player, 0)
      refute Enum.any?(actions, &match?({:unit_activated, _, _}, &1))

      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      guid = @player.guid
      assert [{:unit_activated, ^guid, 77}] = Enum.filter(actions, &match?({:unit_activated, _, _}, &1))
    end

    # The Crate of Valuables of Crimelords of Whitevale (24302), the Malgrave Trail's turret crate (19863) and others: a
    # DespawnUnit row without a delay on the unit, and no Activate row. The unit was gone before it was counted, so such a
    # use never counted.
    test "a unit that its activate spell takes away at once is counted before it goes" do
      guid = @player.guid

      for spell4_id <- [39_360, 28_167, 41_992, 48_504, 45_255] do
        {caster, actions} = Caster.cast(Caster.new(), activation(spell4_id), @player, 0)
        {:schedule, at, id} = List.last(actions)
        {_, actions} = Caster.execute(caster, id, @player, at, @act_world)

        assert [{:unit_activated, ^guid, 77}, {:despawn_unit, 77, 0}] =
                 Enum.filter(actions, &(elem(&1, 0) in [:unit_activated, :despawn_unit])),
               "#{spell4_id}"
      end
    end

    # Quest 5583, #4137: a Hellfire Tank's row offers the use of 35719 (range 5 m) from 15 m.
    test "a use reaches as far as the unit's row offers it, and never less far than its spell" do
      range = fn request ->
        {caster, _} = Caster.cast(Caster.new(), Map.merge(activation(35_719), request), @player, 0)
        [cast] = Map.values(caster.pending)
        cast.spell4.max_range
      end

      assert range.(%{}) == 5.0
      assert range.(%{activate_range: 15.0}) == 15.0
      assert range.(%{activate_range: 3.0}) == 5.0
    end

    # bez-i8x: movement cancels an activate cast only when its spell is Stationary
    # (propertyFlags 0x200); the unit's overrides carry no movement rule.
    test "a Stationary activate cast that the caster's movement cancels credits nothing" do
      # Creature 12537 (Q3781's Captive Exile, Northern Wilds): spell 34512 (Generic Quest
      # Spell (1817) + Busy, propertyFlags 0x40268), the unit's activateSpellCastTime 1500 ms.
      assert BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: 34_512})
      request = Map.put(activation(34_512), :activate_cast_time, 1_500)
      {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)
      {_, _, id} = List.last(actions)

      {caster, actions} = Caster.moved(caster)
      assert actions == ended_early(id, 0x22, 0)
      assert {_, []} = Caster.execute(caster, id, @player, 1_500, @act_world)
    end

    # Quest 6306 "Mender Bender" (#1827, report 2417): the menders' spell 44740 is Stationary
    # (propertyFlags 0x40228), the unit's activateSpellCastTime 2000 ms, and its Activate row
    # lands 2000 ms after the cast bar ends (delayTime). Walking off while the wake-up animation
    # played cancelled the cast, and the step was not counted.
    test "a Stationary activate cast is not cancelled by moving after its cast bar, during the effect delay" do
      assert BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: 44_740})
      request = Map.put(activation(44_740), :activate_cast_time, 2_000)
      {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)
      {:schedule, 4_000, id} = List.last(actions)

      # Past the 1 s grace and the 1 m drift, but after the 2 s bar: the cast is done.
      assert {caster, []} = Caster.moved(caster, nil, {2_300, {1.0, 2.0, 3.0}, {1.0, 2.0, 3.0}})
      assert {caster, []} = Caster.moved(caster, nil, {2_400, {1.0, 2.0, 3.0}, {6.0, 2.0, 3.0}})
      assert Map.has_key?(caster.pending, id)

      {_, actions} = Caster.execute(caster, id, @player, 4_000, @act_world)
      assert {:unit_activated, @player.guid, 77} in actions
    end

    test "the same cast is still cancelled by a real move while its cast bar runs" do
      request = Map.put(activation(44_740), :activate_cast_time, 2_000)
      {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)
      {:schedule, 4_000, id} = List.last(actions)

      assert {caster, [_ | _] = actions} = Caster.moved(caster, nil, {1_500, {1.0, 2.0, 3.0}, {6.0, 2.0, 3.0}})
      assert actions == ended_early(id, 0x22, 0)
      refute Map.has_key?(caster.pending, id)
    end

    test "a Mobile activate cast goes on through movement and credits" do
      # Spell4 1895: a 1500 ms cast with an Activate row and no propertyFlags.
      refute BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: 1895})
      {caster, id} = run(1895)
      assert {caster, []} = Caster.moved(caster)
      assert {caster, []} = Caster.moved(caster, nil, {1_200, {1.0, 2.0, 3.0}, {6.0, 2.0, 3.0}})

      {_, actions} = Caster.execute(caster, id, @player, 1_500, @act_world)
      assert {:unit_activated, @player.guid, 77} in actions
    end

    # Spell4 45693 "Burn Corpse" of "Extra Crispy" (5531): phases at 0, 1 and 3000 ms, the Activate row in the last. The unit
    # counted as the cast began (GitHub #2992). The rest are the other units' spells of that shape, with the time of the row.
    @late_activations %{
      45_693 => 3_000,
      40_541 => 2_000,
      39_706 => 5_000,
      35_336 => 2_000,
      31_568 => 3_000,
      54_657 => 9_000,
      40_768 => 6_000,
      74_602 => 4_000,
      48_405 => 3_000,
      45_063 => 10_000,
      45_064 => 10_000,
      78_386 => 5_000
    }

    # When (ms after the cast) the executions of `spell4_id` credit unit 77.
    defp credited_at(spell4_id) do
      {caster, actions} = Caster.cast(Caster.new(), activation(spell4_id), @player, 0)
      {:schedule, first, id} = List.last(actions)

      Stream.unfold({caster, first}, fn
        nil ->
          nil

        {caster, at} ->
          {caster, actions} = Caster.execute(caster, id, @player, at, @act_world)
          next = Enum.find_value(actions, &with({:schedule, ms, ^id} <- &1, do: {caster, at + ms}, else: (_ -> nil)))
          {{at, Enum.count(actions, fn a -> match?({:unit_activated, _, 77}, a) end)}, next}
      end)
      |> Enum.flat_map(fn {at, n} -> List.duplicate(at, n) end)
    end

    test "a multiphase activate spell credits the unit once, in the phase of its Activate row" do
      for {spell4_id, at} <- @late_activations, do: assert({spell4_id, credited_at(spell4_id)} == {spell4_id, [at]})
    end

    test "a multiphase activate cast broken off before its Activate row credits nothing" do
      {caster, id} = run(45_693)
      {caster, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      refute Enum.any?(actions, &match?({:unit_activated, _, _}, &1))

      {caster, actions} = Caster.moved(caster, nil, {1_500, {1.0, 2.0, 3.0}, {6.0, 2.0, 3.0}})
      assert Enum.any?(actions, &match?({:to_caster, :server_spell_interrupted1, _}, &1))
      assert {_, []} = Caster.execute(caster, id, @player, 3_000, @act_world)
    end

    # 86744 has a cast bar of its own; 35719 is the Hellfire Tank's (5583), whose client sends a press in mid-cast too.
    test "a press of the unit in its cast bar leaves the cast alone: it credits once, in its time" do
      for spell4_id <- [86_744, 35_719] do
        {:ok, %{cast_time: bar}} = BezgelorData.Store.get(:spells, spell4_id)
        assert bar > 200
        {caster, first} = run(spell4_id)

        caster =
          for at <- [100, bar - 100], reduce: caster do
            caster ->
              press = Map.put(activation(spell4_id), :client_cast_id, at)
              {caster, actions} = Caster.cast(caster, press, @player, at)
              refute Enum.any?(actions, &match?({:to_caster, :server_spell_interrupted1, _}, &1))
              refute Enum.any?(actions, &match?({:schedule, _, _}, &1))
              assert actions != []
              caster
          end

        {_, actions} = Caster.execute(caster, first, @player, bar, @act_world)
        assert Enum.count(actions, &match?({:unit_activated, _, 77}, &1)) == 1, "spell #{spell4_id}"
      end
    end

    test "a press of the unit once its bar has run replaces the cast, so it credits once" do
      {caster, first} = run(86_744)
      {:ok, %{cast_time: bar}} = BezgelorData.Store.get(:spells, 86_744)
      {caster, actions} = Caster.cast(caster, activation(86_744), @player, bar)
      assert Enum.any?(actions, &match?({:to_caster, :server_spell_interrupted1, _}, &1))

      assert {_, []} = Caster.execute(caster, first, @player, bar + 100, @act_world)
    end

    test "a new activation cancels the player's other activation cast, whatever its unit" do
      {caster, first} = run(86_744)
      other = %{spell4_id: 86_744, target_id: 78, user_initiated: false, activate_unit: 78}
      {caster, actions} = Caster.cast(caster, other, @player, 100)
      assert Enum.any?(actions, &match?({:to_caster, :server_spell_interrupted1, _}, &1))
      # Only the new cast is left: the first one's execution does nothing.
      assert {_, []} = Caster.execute(caster, first, @player, 1_600, @act_world)
    end

    test "one cast credits a unit once, however many of its casts carry the Activate row" do
      # Spell4 78980 has the Activate row; its proxied child (78978) is cast with it.
      {caster, id} = run(78_980)
      {caster, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      children = for {:schedule, _delay, child} <- actions, child != id, do: child

      credits =
        Enum.count(actions, &match?({:unit_activated, _, 77}, &1)) +
          Enum.reduce(children, 0, fn child, total ->
            {_, more} = Caster.execute(caster, child, @player, 0, @act_world)
            total + Enum.count(more, &match?({:unit_activated, _, 77}, &1))
          end)

      assert credits == 1
    end

    test "a QuestAdvanceObjective row waits for its target prerequisite (quest 7635's three steps)" do
      # Spell4 40566: steps 1, 3 and 5 of quest 7635, told apart by IsObjectiveActive (43).
      {:ok, info} = BezgelorWorld.Quest.Info.get(7635)
      count = length(info.objectives)

      log =
        BezgelorWorld.Quest.QuestLog.new([
          %{id: 7635, state: 1, flags: 0, objectives: List.duplicate(0, count), reset: nil}
        ])

      player = Map.put(@player, :quests, log)
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 40_566, target_id: 77}, player, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, player, 0, @act_world)
      # At most one of the three rows lands: the one for the objective the quest is at.
      assert length(advances(actions)) <= 1

      # With no quest log, none lands.
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 40_566, target_id: 77}, @player, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      assert advances(actions) == []
    end

    test "a console of quest 7635 does its step 1.5 s after its cast, and counts for the console" do
      # Its QuestAdvanceObjective rows have a delayTime of 1500, its row of type 7 none.
      log =
        BezgelorWorld.Quest.QuestLog.new([
          %{id: 7635, state: 1, flags: 0, objectives: [1, 0, 0, 0, 0, 0], reset: nil}
        ])

      player = Map.put(@player, :quests, log)
      request = %{spell4_id: 40_566, target_id: 77, activate_unit: 77}
      {caster, actions} = Caster.cast(Caster.new(), request, player, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, player, 0, @act_world)
      guid = player.guid
      assert [{:quest_advance_later, 1_500, {:quest_advance_by_unit, ^guid, 7635, 1, 1, 77}} = late] = advances(actions)
      # The zone knows of it before the use of the unit counts, which would do the step at once.
      assert [^late | _] = Enum.filter(actions, &(elem(&1, 0) in [:quest_advance_later, :unit_activated]))
    end

    # What does a step of quest 7635, at once or later.
    defp advances(actions) do
      for action <- actions,
          advance = if(elem(action, 0) == :quest_advance_later, do: elem(action, 2), else: action),
          elem(advance, 0) in [:quest_advance_step, :quest_advance_by_unit] and elem(advance, 2) == 7635,
          do: action
    end

    test "a spell with no Activate row credits the unit at its first execution" do
      # Creature2 7174's activate spell 5455 has one effect row, of type 17.
      {caster, id} = run(5455)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      assert {:unit_activated, @player.guid, 77} in actions
    end

    test "any player's spell landing Activate on a unit credits it, not only ClientActivateUnitCast (item casts)" do
      # A plain request: no activate_unit, user-initiated, as an item's ItemSpecial spell is cast.
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 1817, target_id: 77}, @player, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      guid = @player.guid
      assert [{:unit_activated, ^guid, 77}] = Enum.filter(actions, &match?({:unit_activated, _, _}, &1))
    end

    test "a quest-gated item whose spell has no Activate row credits the unit it is used on (Roll Call Sheet, 4944)" do
      # Item2 12573 (quest2IdActivationRequired 4944) casts Spell4 27237, whose only row is RavelSignal (81).
      request = %{spell4_id: 27_237, target_id: 77, item_use: %{guid: 5, item_id: 12_573}}
      {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      guid = @player.guid
      assert [{:unit_activated, ^guid, 77}] = Enum.filter(actions, &match?({:unit_activated, _, _}, &1))
    end

    test "an item that is not quest-gated credits no unit it is used on" do
      # Item2 5 gates on no quest: a potion used with a creature selected activates nothing.
      assert BezgelorData.Store.item_quest_activation_required(5) == 0
      request = %{spell4_id: 27_237, target_id: 77, item_use: %{guid: 5, item_id: 5}}
      {caster, actions} = Caster.cast(Caster.new(), request, @player, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      refute Enum.any?(actions, &match?({:unit_activated, _, _}, &1))
    end

    test "a creature's cast with an Activate row credits nothing" do
      creature = Map.put(@player, :type, :creature)
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 1817, target_id: 77}, creature, 0)
      {_, _, id} = List.last(actions)
      {_, actions} = Caster.execute(caster, id, creature, 0, @act_world)
      refute Enum.any?(actions, &match?({:unit_activated, _, _}, &1))
    end

    test "the quest steps of a mine's activate spell count the unit once" do
      # Spell4 42303: Activate on the target, QuestAdvanceObjective (5593) on the caster.
      {caster, id} = run(42_303)
      {_, actions} = Caster.execute(caster, id, @player, 0, @act_world)
      assert {:unit_activated, @player.guid, 77} in actions
      assert {:quest_advance_by_unit, @player.guid, 5593, 0, 1, 77} in actions
      refute Enum.any?(actions, &match?({:quest_advance_step, _, _, _, _}, &1))
    end
  end

  # bez-i8x (the owner's decision): movement cancels a cast only when its spell is
  # Stationary (Spell4 propertyFlags 0x200, the client's Spell:IsMovingInterrupted after its
  # remap 0x1405689b2); the client's tooltip calls every other cast "Mobile". Spell 4450
  # ("Activate - q2436 and q2437") is a 2 s Normal cast with 0x260; the Esper's Telekinetic
  # Strike (19102, 1.25 s) has no flags.
  @stationary_cast 4450
  @telekinetic_strike 19102

  # #462: Stationary is propertyFlags 0x200 (runtime 0x40), not the table's 0x40 (runtime
  # 0x20, the cast queue's bit). Rows that have only 0x200 reach the server since the
  # extract keeps them (Spell4Casting.json, extracted 2026-12-03 or later).
  test "the Stationary label is propertyFlags 0x200, not 0x40" do
    stationary = [
      # Gather Focus (3 s), Meditate (a channel), Mech Suit (1 s), Rapid Fire's tap
      39_330, 32_818, 38_054, 76_431,
      # Generic Quest Spell 1817 (0x40228), 116 (0x208), Hoverboard Projector 86744 (0x40228)
      1817, 116, 86_744,
      # Call of the Guardian (0x200), the Equivar mount and the hoverboard summon (0x608)
      34_493, 2823, 38_544
    ]

    for id <- stationary,
        do:
          assert(
            BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: id}),
            "#{id} should be Stationary: is Spell4Casting.json older than 2026-12-03? " <>
              "Extract it again (tools/tbl_extractor/extract_game_data.py --only Spell4Casting)"
          )

    # Discharge's pulse (0x4000042): 0x40 without 0x200, Mobile. So are Telekinetic Strike
    # (32893, no flags) and spell 1895 (no flags).
    for id <- [58_832, 32_893, 1895],
        do: refute(BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: id}), "#{id} should be Mobile")
  end

  test "moving cancels a Stationary cast with a cast time" do
    assert BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: @stationary_cast})

    {caster, [_, {:schedule, delay, id}]} =
      Caster.cast(Caster.new(), %{spell4_id: @stationary_cast}, @unit, 0)

    assert delay == 2_000

    {caster, actions} = Caster.moved(caster)
    assert actions == ended_early(id, 0x22, 0)
    refute Caster.casting?(caster)
    assert {_, []} = Caster.execute(caster, id, @unit, delay)
  end

  test "moving doesn't cancel a Mobile cast with a cast time, which goes off" do
    {caster, [_, {:schedule, delay, id}]} =
      Caster.cast(Caster.new(), %{spell4_base_id: @telekinetic_strike, tier: 1}, @unit, 0)

    refute BezgelorWorld.Spell.CastMethod.moving_interrupted?(caster.pending[id].spell4)
    assert delay == 1_250

    assert {caster, []} = Caster.moved(caster)
    assert {caster, []} = Caster.moved(caster, nil, {1_100, {1.0, 2.0, 3.0}, {6.0, 2.0, 3.0}})
    assert Caster.casting?(caster)

    {_caster, actions} = Caster.execute(caster, id, @unit, delay)
    assert List.keyfind(actions, :server_spell_go, 1)
    refute Enum.any?(actions, &match?({_, :server_spell_interrupted1, _}, &1))
  end

  # A player's press of a spell it is still casting (a double-tap of its key) is
  # refused with SpellAlreadyCasting and the cast goes on: a cast never interrupts
  # itself. The owner double-tapped the Esper's Telekinetic Strike (19102: Normal,
  # 1250 ms, global cooldown 1000 ms) and the hoverboard summon (23046: 1500 ms,
  # global cooldown 1500 ms); the second press was queued behind the global
  # cooldown the first started and, replayed, cancelled the first cast (bez-ykw's
  # replacement), so the cast started and stopped.
  describe "a re-press while the spell is being cast" do
    @player Map.put(@unit, :type, :player)

    for {name, base} <- [{"Telekinetic Strike", 19102}, {"the hoverboard summon", 23046}] do
      test "of #{name} is refused and the first cast goes off" do
        base = unquote(base)
        press = fn caster, client_id, now ->
          request = %{spell4_base_id: base, tier: 1, client_cast_id: client_id, confirm_cast: true}
          Caster.cast(caster, request, @player, now)
        end

        {caster, actions} = press.(Caster.new(), 1, 0)
        assert {:to_caster, :server_spell_confirm_cast, _} = List.keyfind(actions, :to_caster, 0)
        {:schedule, delay, first_id} = List.keyfind(actions, :schedule, 0)
        spell4_id = caster.pending[first_id].spell4.id

        # The second press, 200 ms in: refused for its client object, nothing cancelled or queued.
        {caster, actions} = press.(caster, 2, 200)
        assert actions == [{:to_caster, :server_spell_cast_result, encode_result(2, spell4_id, 0x0D)}]
        assert Map.keys(caster.pending) == [first_id]
        assert caster.queued == %{}

        # A continuous-casting resend (no client object) is ignored without a word.
        assert {^caster, []} = press.(caster, 0, 300)

        # Up to the end of the cast bar presses are refused, never queued behind the
        # global cooldown to replay later.
        bar = caster.pending[first_id].spell4.cast_time
        {caster, actions} = press.(caster, 3, bar - 1)
        assert [{:to_caster, :server_spell_cast_result, _}] = actions
        assert caster.queued == %{}

        # The first cast runs to its end.
        {caster, actions} = Caster.execute(caster, first_id, @player, delay)
        assert List.keyfind(actions, :server_spell_go, 1)
        refute Enum.any?(actions, &match?({_, :server_spell_interrupted1, _}, &1))
        refute Caster.casting?(caster)

        # Once it has gone off, the next press casts again (after the global cooldown).
        later = max(delay, Caster.global_cooldown_until(caster) || 0)
        {_caster, actions} = press.(caster, 4, later)
        assert {:to_caster, :server_spell_confirm_cast, _} = List.keyfind(actions, :to_caster, 0)
      end
    end
  end

  test "the player can cancel a pending cast (SpellCancelled); unknown casts are ignored" do
    # (A normal cast: ClientSideInteraction spells, castMethod 5, wait for the client instead.)
    spell =
      Store.list(:spells)
      |> Enum.find(&(&1.cast_time > 0 and &1.tier_index == 1 and BezgelorWorld.Spell.CastMethod.of(&1) == 0))

    {caster, [_, {:schedule, _, id}]} =
      Caster.cast(Caster.new(), %{spell4_base_id: spell.base_spell_id}, @unit, 0)

    assert {^caster, []} = Caster.stop(caster, id + 100)

    {caster, actions} = Caster.stop(caster, id)
    assert actions == ended_early(id, 0x06, 0)
    refute Caster.casting?(caster)
  end

  test "moving doesn't cancel instant casts" do
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)
    assert {^caster, []} = Caster.moved(caster)
  end

  # A stationary channel (propertyFlags 0x200) pressed while running goes off (bez-vzd, the
  # owner's call): movement in its first 1000 ms, and drift within 1.0 m (horizontal) of
  # where the caster stood when that grace ended, don't cancel it. Meditate's channel 32818
  # (propertyFlags 0x10000200): pulses at 1000, 2000, 3000, 4000 and 5000 ms. Discharge's
  # pulse 58832 (0x4000042: 0x40 without 0x200) is Mobile and pulses through anything.
  describe "a cast that ends early ends for the other players too (bez-s052)" do
    # Zone.Instance interrupt_player_cast/2 (CCInterrupt 0x101) and cancel_casts_on_death/2
    # (CasterDead 0x39) pass the caster's guid; both perform these actions as they are.
    test "an interrupting crowd control: the caster's interrupt as before, and the viewers'" do
      {caster, [_, {:schedule, _, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: @stationary_cast}, @unit, 0)

      {caster, actions} = Caster.interrupt(caster, 0x101, @unit.guid)
      assert actions == ended_early(id, 0x101, @unit.guid)
      refute Caster.casting?(caster)
    end

    test "the caster died: CasterDead for the caster, the end for everyone else, for each cast" do
      {caster, [_, {:schedule, _, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: @stationary_cast}, @unit, 0)

      {_caster, actions} = Caster.interrupt(caster, 0x39, @unit.guid)
      assert actions == ended_early(id, 0x39, @unit.guid)
    end

    test "nothing pending: nothing is sent to anyone" do
      assert {_caster, []} = Caster.interrupt(Caster.new(), 0x101, @unit.guid)
      assert {_caster, []} = Caster.moved(Caster.new(), @unit.guid)
    end
  end

  describe "a stationary channel and movement" do
    @meditate 32_818
    @discharge_pulse 58_832
    @at {10.0, 2.0, 10.0}

    defp channel(spell4_id \\ @meditate) do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id}, @unit, 0)
      {:schedule, _delay, id} = List.keyfind(actions, :schedule, 0)
      {caster, id}
    end

    test "a Mobile channel (Discharge's pulse, 0x40 without 0x200) pulses through real movement" do
      refute BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: @discharge_pulse})
      {caster, id} = channel(@discharge_pulse)
      {caster, _} = Caster.execute(caster, id, @unit, 410)
      assert {caster, []} = Caster.moved(caster, nil, {500, @at, east(4.0)})
      {caster, _} = Caster.execute(caster, id, @unit, 820)
      assert {caster, []} = Caster.moved(caster, nil, {1_100, east(4.0), east(9.0)})
      assert {caster, []} = Caster.moved(caster)

      {caster, actions} = Caster.execute(caster, id, @unit, 1_230)
      assert List.keyfind(actions, :server_spell_go, 1)
      refute Map.has_key?(caster.pending, id)
    end

    defp east(m), do: {10.0 + m, 2.0, 10.0}

    test "movement within the grace doesn't cancel it, and every pulse goes off" do
      assert BezgelorWorld.Spell.CastMethod.moving_interrupted?(%{id: @meditate})
      {caster, id} = channel()

      # The run the player was in when it pressed: 0.7 m every 100 ms up to 900 ms.
      caster =
        Enum.reduce(1..9, caster, fn n, caster ->
          {caster, actions} = Caster.moved(caster, nil, {n * 100, east((n - 1) * 0.7), east(n * 0.7)})
          assert actions == []
          caster
        end)

      {caster, gos} =
        Enum.reduce([1_000, 2_000, 3_000, 4_000, 5_000], {caster, 0}, fn at, {caster, gos} ->
          {caster, actions} = Caster.execute(caster, id, @unit, at)
          {caster, gos + Enum.count(actions, &match?({_, :server_spell_go, _}, &1))}
        end)

      assert gos == 5
      refute Map.has_key?(caster.pending, id)
    end

    test "after the grace small drift keeps it and real movement cancels it" do
      {caster, id} = channel()
      {caster, _} = Caster.execute(caster, id, @unit, 1_000)

      # Measured from where the caster stood when the grace ended (@at), horizontally.
      assert {caster, []} = Caster.moved(caster, nil, {1_050, @at, east(0.5)})
      assert {caster, []} = Caster.moved(caster, nil, {1_080, east(0.5), east(0.9)})
      assert {caster, []} = Caster.moved(caster, nil, {1_100, east(0.9), {10.5, 5.0, 10.0}})
      assert Map.has_key?(caster.pending, id)

      # (The pulses' proxied casts are instant: movement leaves them alone.)
      {caster, actions} = Caster.moved(caster, nil, {1_150, {10.5, 5.0, 10.0}, east(3.0)})
      assert actions == ended_early(id, 0x22, 0)
      refute Map.has_key?(caster.pending, id)
    end

    test "the first move past the grace is measured from where the caster stood until then" do
      {caster, _id} = channel()
      assert {caster, []} = Caster.moved(caster, nil, {500, @at, east(2.0)})
      # Stood at 2 m when the grace ended; 2.8 m is 0.8 m from there.
      assert {caster, []} = Caster.moved(caster, nil, {1_100, east(2.0), east(2.8)})
      assert {_caster, [_interrupted, _viewers]} = Caster.moved(caster, nil, {1_150, east(2.8), east(3.2)})
    end

    test "without a clock or positions any movement cancels it, as before" do
      {caster, _id} = channel()
      assert {_caster, [{:to_caster, :server_spell_interrupted1, _}, {:to_others, :server_spell_interrupted1, _}]} =
               Caster.moved(caster)
    end

    # A Stationary cast-time cast has the same grace and drift.
    test "a Stationary cast-time cast has the same grace, and real movement after it cancels it" do
      {caster, [_, {:schedule, _, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: @stationary_cast}, @unit, 0)

      assert {caster, []} = Caster.moved(caster, nil, {100, @at, east(0.7)})
      assert {caster, []} = Caster.moved(caster, nil, {1_050, east(0.7), east(1.2)})
      assert Map.has_key?(caster.pending, id)

      {caster, actions} = Caster.moved(caster, nil, {1_100, east(1.2), east(3.7)})
      assert actions == ended_early(id, 0x22, 0)
      refute Map.has_key?(caster.pending, id)
    end
  end

  test "works with negative monotonic clocks (the BEAM's usual range)" do
    now = -576_460_000_000
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, now)
    assert [{:to_all, :server_spell_start, _}, {:schedule, _delay, id}] = actions

    {caster, _} = Caster.execute(caster, id, @unit, now)
    {_, actions} = Caster.cast(caster, %{spell4_base_id: @kick}, @unit, now + 1_000)
    assert [{:to_caster, :server_spell_cast_result, _}] = actions
  end

  test "the spell's telegraphs are placed at the caster on execution" do
    {caster, [_, {:schedule, _delay, id}]} =
      Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)

    {_caster, _actions} = Caster.execute(caster, id, @unit, 0)

    {:ok, kick} = Store.get_spell4_for_tier(@kick, 1)

    assert [
             %BezgelorCore.Telegraph{
               telegraph_damage: %{id: 168},
               position: {1.0, 2.0, 3.0},
               yaw: 1.5
             }
           ] =
             Caster.telegraphs(kick, @unit)
  end

  test "execution waits for the spell's effect delay (Kick's blow lands 166 ms in)" do
    {_caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @kick}, @unit, 0)
    assert {:schedule, 166, _} = List.keyfind(actions, :schedule, 0)

    # Relentless Strikes' proxy fires 266 ms in.
    {_caster, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless_strikes}, @unit, 0)
    assert {:schedule, 266, _} = List.keyfind(actions, :schedule, 0)
  end

  describe "mount effects" do
    @player Map.put(@unit, :type, :player)

    test "SummonMount (Equivar, 2823): a 1.5 s cast, then the zone summons the mount after SpellGo" do
      {caster, [{:to_all, :server_spell_start, _}, {:schedule, 1500, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: 2823}, @player, 0)

      {_caster, actions} = Caster.execute(caster, id, @player, 1500)

      assert [
               {:to_all, :server_spell_go, _},
               {:spell_success, 2823, []},
               {:cast_executed, 2823},
               {:recent_event, 0x2000_0001, 8},
               {:summon_mount, 0x2000_0001, effect},
               {:schedule_finish, 0, ^id}
             ] = actions
      assert effect == %{spell4_id: 2823, creature_id: 8725, vehicle_id: 1, item_display_id: 0}
    end

    test "a hoverboard's SummonMount names the pilot's board" do
      {caster, [_, {:schedule, _, id}]} = Caster.cast(Caster.new(), %{spell4_id: 38544}, @player, 0)
      {_caster, actions} = Caster.execute(caster, id, @player, 1500)

      assert {:summon_mount, _, %{creature_id: 34552, vehicle_id: 411, item_display_id: 6976}} =
               List.keyfind(actions, :summon_mount, 0)
    end

    # Storm the Gates (4670): the Mark IX Rocket Bike is a quest unit (Creature2 17195) whose
    # activate spell 39310 carries a SummonVehicle effect (type 0x06) for Creature2 22404 with
    # UnitVehicle 317, which the caster never handled, so the bike vanished and nothing rode up.
    test "SummonVehicle (the Mark IX Rocket Bike, 39310): the zone summons its vehicle" do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: 39310}, @player, 0)

      actions =
        case List.keyfind(actions, :schedule, 0) do
          {:schedule, delay, id} -> elem(Caster.execute(caster, id, @player, delay), 1)
          nil -> actions
        end

      assert {:summon_mount, _, %{creature_id: 22404, vehicle_id: 317}} =
               List.keyfind(actions, :summon_mount, 0)
    end

    test "summon_vehicle_ok?/1: the caster's own effect, with a pilot seat, and no other" do
      # The rocket bike's row (UnitVehicle 317: one pilot) and a self-targeted turret.
      assert Caster.summon_vehicle_ok?(%{targetFlags: 1, dataBits01: 317})
      # targetFlags 2 is whoever the spell hits (Chua Cruiser row 27172), not the caster.
      refute Caster.summon_vehicle_ok?(%{targetFlags: 2, dataBits01: 261})
      # UnitVehicle 24 has no pilot seat (numberPilots 0): nobody could ride it.
      refute Caster.summon_vehicle_ok?(%{targetFlags: 1, dataBits01: 24})
      # No vehicle named.
      refute Caster.summon_vehicle_ok?(%{targetFlags: 1, dataBits01: 0})
    end

    test "UnlockMount (48517 unlocks 2823)" do
      {caster, [_, {:schedule, delay, id}]} = Caster.cast(Caster.new(), %{spell4_id: 48517}, @player, 0)
      {_caster, actions} = Caster.execute(caster, id, @player, delay)
      assert {:unlock_mount, 0x2000_0001, 2823} = List.keyfind(actions, :unlock_mount, 0)
    end

    test "mount effects only land on players" do
      creature = Map.put(@unit, :type, :creature)
      {caster, [_, {:schedule, _, id}]} = Caster.cast(Caster.new(), %{spell4_id: 2823}, creature, 0)
      {_caster, actions} = Caster.execute(caster, id, creature, 1500)
      refute List.keyfind(actions, :summon_mount, 0)
    end
  end
end
