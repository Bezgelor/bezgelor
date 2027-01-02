defmodule BezgelorWorld.Spell.RestrictorFieldTest do
  @moduledoc """
  GitHub #2911 (M21): the Medic's Restrictor, "Blink backward and leave behind a field that lasts for
  $(spell=38287.auraDuration)s. Apply a Snare to foes inside the field every $(eff=131274.tickTimeMS)s"
  (text 306769). Its ForcedMove row 81851 is kind 1, 12 m, and blinked the Medic forward. Its Proxy row 82064 casts
  the field 38287, which was placed where the Medic landed and snared nobody who was where the Medic had stood.

  On a clock of its own: `play/2` runs the cast's timers in order, and says where each unit stands at each moment.
  In a real zone: `BezgelorWorld.Combat.RestrictorFieldZoneTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, SupportEffects, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @restrictor 38_279
  @field 38_287
  @snare 77_118
  # The eighth tier and its field (6 s) and Snare.
  @restrictor_t8 60_010
  @field_t8 60_018
  @snare_t8 77_127

  @medic 0x2000_0001
  @ally 0x2000_0002
  @foe 0x4000_0001

  # The Medic faces yaw 0 (-z). The field is 30 m wide and 12 m deep, 1 m ahead of where the Medic stood:
  # x 85 to 115, z 93 to 105.
  @start {100.0, 0.0, 100.0}
  @in_field {100.0, 0.0, 96.0}
  @outside {100.0, 0.0, 70.0}

  defp player(guid, position, yaw \\ 0.0) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 50),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp foe(position) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: @foe,
        type: :creature,
        creature_id: 11_441,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 50,
        health: 100_000,
        max_health: 100_000
      },
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      ai: AI.new(position)
    })
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Casts `spell4_id` at 0 ms and runs every timer: `[{ms, action}]`. `at.(ms)` gives the other units then;
  # the Medic stands where its last move put it, facing `opts[:turns_to]` once it has moved. `opts[:during]`:
  # `{ms, fun}`, `fun.(caster)` run once, at the first timer from `ms` on. `opts[:late]`: by how many ms each timer after
  # the first is late.
  defp play(spell4_id, at, opts \\ []) do
    medic = player(@medic, @start, Keyword.get(opts, :yaw, 0.0))

    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: true}, medic, 0)

    loop(caster, medic, at, opts, enqueue([], actions, 0), stamp(actions, 0))
  end

  defp loop(_caster, _medic, _at, _opts, [], log), do: log

  defp loop(caster, medic, at, opts, [{now, timer} | queue], log) do
    {caster, opts, extra} =
      case opts[:during] do
        {ms, fun} when now >= ms ->
          {caster, actions} = fun.(caster)
          {caster, Keyword.delete(opts, :during), actions}

        _ ->
          {caster, opts, []}
      end

    {caster, actions} =
      case timer do
        {:schedule, id} -> Caster.execute(caster, id, medic, now, world([medic | at.(now)]))
        {:schedule_finish, id} -> Caster.finish_due(caster, id, fn _guids -> :none end, now)
      end

    medic =
      Enum.reduce(actions, medic, fn
        {:forced_move, @medic, to}, medic ->
          %{
            medic
            | position: to,
              rotation: {Keyword.get(opts, :turns_to, elem(medic.rotation, 0)), 0.0, 0.0}
          }

        _, medic ->
          medic
      end)

    loop(
      caster,
      medic,
      at,
      opts,
      enqueue(queue, actions, now + Keyword.get(opts, :late, 0)),
      log ++ stamp(extra ++ actions, now)
    )
  end

  defp enqueue(queue, actions, now) do
    timers =
      for {kind, delay, id} <- actions,
          kind in [:schedule, :schedule_finish],
          do: {now + delay, {kind, id}}

    Enum.sort_by(queue ++ timers, &elem(&1, 0))
  end

  defp stamp(actions, now), do: Enum.map(actions, &{now, &1})

  defp snared(log, guid, snare \\ @snare),
    do: for({ms, {:apply_aura, ^guid, %{spell4_id: ^snare, cc_state: 21}}} <- log, do: ms)

  defp moved(log), do: for({_ms, {:forced_move, @medic, to}} <- log, do: to)
  defp still(units), do: fn _ms -> units end

  describe "ForcedMove kinds on the caster" do
    # The client's own test spells name the kinds: 1120 "[TEST] Knockback - Self Blink Forwards" (text 20992) is
    # kind 0 and 1121 "[TEST] Knockback - Self Blink Backwards" (20993) kind 1, both 10 m.
    test "kind 0 goes forward and kind 1 backward, by the client's test spells" do
      for {spell4_id, kind, z} <- [{1120, 0, 90.0}, {1121, 1, 110.0}] do
        [%{dataBits00: ^kind} = row] =
          for row <- Store.get_spell4_effects(spell4_id), do: Map.put_new(row, :dataBits00, 0)

        medic = player(@medic, @start)
        targets = [%{flags: 1, unit: medic, effects: []}]

        assert {_, [{:forced_move, @medic, {x, _, ^z}}], _} =
                 SupportEffects.apply(
                   3,
                   row,
                   1,
                   hd(targets),
                   0,
                   %{id: spell4_id},
                   medic,
                   [],
                   {targets, [], []}
                 )

        assert_in_delta x, 100.0, 0.001
      end
    end

    test "kind 1 still moves no other unit" do
      row = %{dataBits00: 1, dataBits01: 0x41400000, dataBits02: 0x41400000}
      medic = player(@medic, @start)
      target = %{flags: 2, unit: foe(@in_field), effects: []}

      assert {_, [], _} =
               SupportEffects.apply(
                 3,
                 row,
                 1,
                 target,
                 0,
                 %{id: @restrictor},
                 medic,
                 [],
                 {[target], [], []}
               )

      # (the same foe is pushed by a kind that does move others)
      assert {_, [{:forced_move, @foe, _}], _} =
               SupportEffects.apply(
                 3,
                 %{row | dataBits00: 4},
                 1,
                 target,
                 0,
                 %{id: @restrictor},
                 medic,
                 [],
                 {[target], [], []}
               )
    end
  end

  test "Restrictor blinks 12 m backward, whichever way the Medic faces" do
    assert [{x, _, z}] = moved(play(@restrictor, still([])))
    assert_in_delta x, 100.0, 0.001
    assert_in_delta z, 112.0, 0.001

    # Facing -x: backward is +x.
    assert [{x, _, z}] = moved(play(@restrictor, still([]), yaw: :math.pi() / 2))
    assert_in_delta x, 112.0, 0.001
    assert_in_delta z, 100.0, 0.001
  end

  test "the field stands where the Medic stood, on its positional unit, and says so to the client" do
    log = play(@restrictor, still([]))
    assert [{0, field}] = for({ms, {:spawn_field_unit, field}} <- log, do: {ms, field})
    assert field.creature_id == 16_623
    assert field.position == @start

    assert [start] =
             for(
               {_, {_, :server_spell_start, bin}} <- log,
               s = Decode.start(bin),
               s.spell4_id == @field,
               do: s
             )

    assert start.field_position == @start
    assert start.primary_target_id == field.guid
  end

  test "a foe in the field is snared every 0.5 s for its 4 s; one where the Medic lands is not" do
    assert snared(play(@restrictor, still([foe(@in_field)])), @foe) == Enum.to_list(0..4_000//500)
    assert snared(play(@restrictor, still([foe({100.0, 0.0, 112.0})])), @foe) == []
    assert snared(play(@restrictor, still([foe(@outside)])), @foe) == []
  end

  test "the Snare lasts 2 s" do
    log = play(@restrictor, still([foe(@in_field)]))

    durations =
      for {_, {:apply_aura, @foe, %{spell4_id: @snare, duration: ms}}} <- log, uniq: true, do: ms

    assert durations == [2_000]
  end

  test "an ally and the Medic in the field are not targets" do
    log = play(@restrictor, still([player(@ally, @in_field), foe(@in_field)]))
    assert snared(log, @foe) != []
    assert snared(log, @ally) == []
    assert snared(log, @medic) == []

    aimed =
      for {_, {_, :server_spell_start, bin}} <- log,
          s = Decode.start(bin),
          s.spell4_id == @snare,
          uniq: true,
          do: s.primary_target_id

    assert aimed == [@foe]
  end

  test "a foe that walks in is snared from then on, and one that walks out no more" do
    walks_in = fn ms -> [foe(if(ms < 1_200, do: @outside, else: @in_field))] end
    assert snared(play(@restrictor, walks_in), @foe) == Enum.to_list(1_500..4_000//500)

    walks_out = fn ms -> [foe(if(ms < 1_200, do: @in_field, else: @outside))] end
    assert snared(play(@restrictor, walks_out), @foe) == [0, 500, 1_000]
  end

  test "the field keeps its facing when the Medic turns" do
    # 12 m to the side: in the field as laid (15 m to each side), out of it turned a quarter (7 m).
    log = play(@restrictor, still([foe({112.0, 0.0, 99.0})]), turns_to: :math.pi() / 2)
    assert snared(log, @foe) == Enum.to_list(0..4_000//500)
  end

  test "the field and its unit go when its 4 s are up, and it is announced to the client once" do
    log = play(@restrictor, still([foe(@in_field)]))
    [field] = for {_, {:spawn_field_unit, field}} <- log, do: field
    assert [4_000] = for({ms, {:despawn_field_unit, guid}} <- log, guid == field.guid, do: ms)

    [id] =
      for {_, {_, :server_spell_start, bin}} <- log,
          s = Decode.start(bin),
          s.spell4_id == @field,
          do: s.server_unique_id

    assert [0] =
             for(
               {ms, {_, :server_spell_go, bin}} <- log,
               Decode.go(bin).server_unique_id == id,
               do: ms
             )
  end

  test "crowd control on the Medic leaves the field standing; the Medic's death ends it" do
    log =
      play(@restrictor, still([foe(@in_field)]),
        during: {1_200, &Caster.interrupt_controlled(&1, 0x101, player(@medic, @start), 1_200)}
      )

    assert snared(log, @foe) == Enum.to_list(0..4_000//500)

    log =
      play(@restrictor, still([foe(@in_field)]),
        during: {1_200, &Caster.interrupt(&1, 0x24, player(@medic, @start), 1_200)}
      )

    assert snared(log, @foe) == [0, 500, 1_000]
    assert Enum.any?(log, &match?({_, {:despawn_field_unit, _}}, &1))
  end

  # {press, its field's ms, its Snare}: a field of 4.25 s ends between two ticks, so its last one is at 4 s.
  @tiers [
    {60_003, 4_250, 77_120},
    {60_004, 4_500, 77_121},
    {60_005, 4_750, 77_122},
    {60_006, 5_000, 77_123},
    {60_007, 5_250, 77_124},
    {60_008, 5_500, 77_125},
    {60_009, 5_750, 77_126}
  ]

  test "every tier's field snares every 0.5 s from its start, as it ends too when a tick falls there, and goes on time" do
    for {press, ms, snare} <- @tiers do
      log = play(press, still([foe(@in_field)]))
      assert {press, snared(log, @foe, snare)} == {press, Enum.to_list(0..ms//500)}
      assert {press, [ms]} == {press, for({at, {:despawn_field_unit, _}} <- log, do: at)}
    end
  end

  test "timers that come late do not cost the field the tick at its end, nor put its ticks off" do
    for late <- [1, 20, 100] do
      times = snared(play(@restrictor, still([foe(@in_field)]), late: late), @foe)
      assert {late, length(times)} == {late, 9}
      assert_in_delta List.last(times) - hd(times), 4_000, late
    end
  end

  test "the eighth tier's field lasts 6 s with its own Snare, beside the Deflect on the Medic" do
    log = play(@restrictor_t8, still([foe(@in_field)]))
    assert snared(log, @foe, @snare_t8) == Enum.to_list(0..6_000//500)
    assert Enum.any?(log, &match?({_, {:apply_aura, @medic, %{spell4_id: 70_663}}}, &1))

    assert Enum.any?(log, fn
             {_, {_, :server_spell_start, bin}} -> Decode.start(bin).spell4_id == @field_t8
             _ -> false
           end)
  end
end
