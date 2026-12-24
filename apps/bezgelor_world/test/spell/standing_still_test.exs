defmodule BezgelorWorld.Spell.StandingStillTest do
  @moduledoc """
  The tier 4 bonus of Telekinetic Strike and Mind Over Body, "while standing still for the full
  cast" (tooltip texts 507892 and 507793; GitHub #2911).

  Client data: from Spell4 rank 5 (tier 4) on, each has two damage or heal rows, one for a caster
  under 77165 / 77237 (prerequisites 35955 / 36007) and one for a caster who is not (35956 /
  36008). Nothing put the caster under them, so the lower row always ran.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Vital}

  @caster 0x2000_0001
  @foe 0x4000_0001
  @pos {100.0, 0.0, 100.0}
  @cast_ms 1_250
  @power 1.0e8

  @strike 52_354
  @heal 54_900
  @strikes Enum.to_list(52_354..52_358)
  @heals Enum.to_list(54_900..54_904)
  # The prerequisites of a rank's standing still row and of its other row.
  @strike_rows {35_955, 35_956}
  @heal_rows {36_007, 36_008}

  defp esper do
    vitals =
      for v <- Enum.to_list(5..11) ++ [15, 18, 19],
          {:ok, c} <- [Vital.canonical(v, 3)],
          into: %{},
          do: {c, 1_000.0}

    %{
      guid: @caster,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 1,
      max_health: 2_000_000_000,
      shield: 0,
      max_shield: 0,
      # So much power that a row's flat part does not count: amounts are as the coefficients.
      properties:
        Map.merge(PlayerProperties.base(3, 50), %{
          35 => @power,
          36 => @power,
          102 => 0.0,
          154 => 0.0
        }),
      alive?: true,
      class: 3,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp foe do
    %{
      guid: @foe,
      type: :creature,
      entity_type: 0,
      position: BezgelorCore.Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 4.0),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 2_000_000_000,
      max_health: 2_000_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{33 => 0.0, 34 => 0.0, 58 => 0.0, 101 => 0.0, 102 => 0.0, 164 => 0.0},
      alive?: true,
      auras: []
    }
  end

  # No luck: a middling roll, no critical hit.
  defp world(esper) do
    units = [esper, foe()]

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        _low, high -> high
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Press `spell4_id` at `now`: the caster's state and the cast's id.
  defp press(state, spell4_id, now, esper \\ esper()) do
    target = if damage?(spell4_id), do: @foe, else: @caster
    request = %{spell4_id: spell4_id, target_id: target, client_cast_id: now + 1}
    {state, actions} = Caster.cast(state, request, esper, now)
    assert [{:schedule, @cast_ms, id}] = for({:schedule, _, _} = s <- actions, do: s)
    {state, id}
  end

  defp damage?(spell4_id),
    do: Enum.any?(Store.get_spell4_effects(spell4_id), &(Map.get(&1, :effectType) == 8))

  # The caster's position updates, `{ms after the press, position}`, of a cast pressed at `now`.
  defp walk(state, steps, now) do
    {state, _at} =
      Enum.reduce(steps, {state, @pos}, fn {ms, to}, {state, from} ->
        assert {state, []} = Caster.moved(state, @caster, {now + ms, from, to})
        {state, to}
      end)

    state
  end

  # The cast executes with its caster at `position`: the state, and the damage or heal it did, as
  # a coefficient of the caster's power (a quarter of the power property counts).
  defp finish(state, id, now, position) do
    esper = %{esper() | position: position}
    {state, actions} = Caster.execute(state, id, esper, now + @cast_ms, world(esper))

    actions =
      Enum.flat_map(actions, fn
        {:impact, _ms, _guid, landed, _blocked} -> landed
        action -> [action]
      end)

    assert [amount] =
             for(a <- actions, elem(a, 0) in [:damage, :heal], do: elem(a, 2))

    {state, amount / (@power / 4)}
  end

  defp coefficient(spell4_id, steps \\ []) do
    {state, id} = press(Caster.new(), spell4_id, 0)
    {_ms, at} = List.last([{0, @pos} | steps])
    {_state, amount} = state |> walk(steps, 0) |> finish(id, 0, at)
    amount
  end

  # The coefficient of the rank's row with that caster prerequisite.
  defp row(spell4_id, prerequisite) do
    assert [row] =
             for(
               r <- Store.get_spell4_effects(spell4_id),
               Map.get(r, :prerequisiteIdCasterApply) == prerequisite,
               do: r
             )

    row.parameterValue00
  end

  defp away({x, y, z}, metres), do: {x + metres, y, z}

  for {name, spells, {still, moving}} <- [
        {"Telekinetic Strike", @strikes, @strike_rows},
        {"Mind Over Body", @heals, @heal_rows}
      ],
      spell4_id <- spells do
    describe "#{name} (Spell4 #{spell4_id})" do
      test "a full cast standing still runs the row for it" do
        assert_in_delta coefficient(unquote(spell4_id)),
                        row(unquote(spell4_id), unquote(still)),
                        0.001
      end

      test "a step in the middle of the cast runs the other row" do
        assert_in_delta coefficient(unquote(spell4_id), [{600, away(@pos, 1.5)}]),
                        row(unquote(spell4_id), unquote(moving)),
                        0.001
      end
    end
  end

  describe "what counts as standing still" do
    test "stepping away and back again does not" do
      steps = [{400, away(@pos, 1.0)}, {800, @pos}]
      assert_in_delta coefficient(@strike, steps), 0.5628, 0.001
      assert_in_delta coefficient(@heal, steps), 0.5341, 0.001
    end

    test "nor does creeping away, however short each step" do
      steps = for n <- 1..10, do: {n * 100, away(@pos, n * 0.04)}
      assert_in_delta coefficient(@strike, steps), 0.5628, 0.001
    end

    test "a client's position jitter at rest does" do
      steps = for n <- 1..5, do: {n * 200, away(@pos, rem(n, 2) * 0.01)}
      assert_in_delta coefficient(@strike, steps), 0.9107, 0.001
      assert_in_delta coefficient(@heal, steps), 0.7841, 0.001
    end

    test "being moved by the server (no movement of the client's) does not" do
      {state, id} = press(Caster.new(), @strike, 0)
      {_state, amount} = finish(state, id, 0, away(@pos, 1.0))
      assert_in_delta amount, 0.5628, 0.001
    end

    test "a move without its clock and positions ends it too" do
      {state, id} = press(Caster.new(), @heal, 0)
      assert {state, []} = Caster.moved(state, @caster)
      {_state, amount} = finish(state, id, 0, @pos)
      assert_in_delta amount, 0.5341, 0.001
    end
  end

  describe "it belongs to one cast" do
    test "a cancelled cast leaves nothing for the next one, which moves" do
      {state, first} = press(Caster.new(), @strike, 0)
      {state, _} = Caster.stop(state, first, @caster)
      refute Caster.casting?(state)

      {state, second} = press(state, @strike, 5_000)
      state = walk(state, [{600, away(@pos, 1.5)}], 5_000)
      {_state, amount} = finish(state, second, 5_000, away(@pos, 1.5))
      assert_in_delta amount, 0.5628, 0.001
    end

    test "nor does an interrupted one, for the other ability" do
      {state, _first} = press(Caster.new(), @strike, 0)
      {state, _} = Caster.interrupt(state, 0x101, @caster)
      refute Caster.casting?(state)

      {state, second} = press(state, @heal, 5_000)
      state = walk(state, [{600, away(@pos, 1.5)}], 5_000)
      {_state, amount} = finish(state, second, 5_000, away(@pos, 1.5))
      assert_in_delta amount, 0.5341, 0.001
    end

    test "a cast cancelled after a step does not cost the next one its bonus" do
      {state, first} = press(Caster.new(), @heal, 0)
      state = walk(state, [{600, away(@pos, 1.5)}, {700, @pos}], 0)
      {state, _} = Caster.stop(state, first, @caster)

      {state, second} = press(state, @heal, 5_000)
      {_state, amount} = finish(state, second, 5_000, @pos)
      assert_in_delta amount, 0.7841, 0.001
    end

    test "a full cast leaves nothing for the next one, which moves" do
      {state, first} = press(Caster.new(), @strike, 0)
      {state, amount} = finish(state, first, 0, @pos)
      assert_in_delta amount, 0.9107, 0.001

      {state, second} = press(state, @strike, 5_000)
      state = walk(state, [{600, away(@pos, 1.5)}], 5_000)
      {_state, amount} = finish(state, second, 5_000, away(@pos, 1.5))
      assert_in_delta amount, 0.5628, 0.001
    end
  end

  test "below tier 4 standing still changes nothing" do
    for {spell4_id, amount} <- [
          {32_893, 0.336},
          {52_353, 0.5061},
          {32_820, 0.3281},
          {54_899, 0.4826}
        ] do
      assert_in_delta coefficient(spell4_id), amount, 0.001
      assert_in_delta coefficient(spell4_id, [{600, away(@pos, 1.5)}]), amount, 0.001
    end
  end
end

defmodule BezgelorWorld.Spell.StandingStillZoneTest do
  @moduledoc """
  The same bonus in a zone: real casts, and the position updates a client sends.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @strike 52_354
  @heal 54_900

  setup do
    {{world, instance} = zone, world_id} = start_zone()

    player =
      enter_player(zone, 1,
        position: @pos,
        health: 10_000_000,
        class: 3,
        level: 50,
        report: false
      )

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 6.0), health: 100_000_000, level: 50)

    # Enough power for the rows' coefficients to tell, and no critical or multi-hits.
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(
        state.player_info[player].properties,
        &Map.merge(&1, %{35 => 1.0e6, 36 => 1.0e6, 34 => 0.0, 102 => 0.0, 154 => 0.0})
      )
    end)

    {:ok, zone: zone, player: player, mob: mob}
  end

  # What a Telekinetic Strike takes from the foe, `during` run 500 ms into its 1250 ms cast.
  defp strike(ctx, n, during \\ fn -> :ok end) do
    before = creature(ctx.zone, ctx.mob).entity.health
    cast(ctx.zone, ctx.player, {:spell4, @strike}, ctx.mob, n)
    Process.sleep(500)
    during.()
    Process.sleep(1_500)
    before - creature(ctx.zone, ctx.mob).entity.health
  end

  # What a Mind Over Body gives its hurt caster.
  defp heal(ctx, n, during \\ fn -> :ok end) do
    # Out of combat a player regains 1/200 of the maximum each tick, more than the heal here: wait
    # for the foe to engage.
    eventually(
      fn -> MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.player) end,
      5_000,
      "the foe never engaged the player"
    )

    # Room for the whole heal: the zone caps health at what the player's properties give.
    :ok =
      Instance.update_entity(
        ctx.zone,
        ctx.player,
        &%{&1 | health: 1_000_000, max_health: 100_000_000}
      )

    cast(ctx.zone, ctx.player, {:spell4, @heal}, ctx.player, n)
    Process.sleep(500)
    during.()
    Process.sleep(1_500)
    player(ctx.zone, ctx.player).health - 1_000_000
  end

  defp step(ctx, metres, yaw \\ 0.0) do
    {x, y, z} = @pos
    move(ctx.zone, ctx.player, {x + metres, y, z}, yaw)
  end

  # Each amount rolls 95 to 102 %.
  test "a step in the middle of Telekinetic Strike costs its bonus, turning does not", ctx do
    still = strike(ctx, 1)
    moved = strike(ctx, 2, fn -> step(ctx, 0.5) end)
    # Stood still at the new place, turning a little in the middle.
    turned = strike(ctx, 3, fn -> step(ctx, 0.5, 0.05) end)

    assert moved > 0
    assert_in_delta still / moved, 0.9107 / 0.5628, 0.15
    assert_in_delta turned / moved, 0.9107 / 0.5628, 0.15
  end

  test "a step in the middle of Mind Over Body costs its bonus, and so does a step and back",
       ctx do
    still = heal(ctx, 1)

    back =
      heal(ctx, 2, fn ->
        step(ctx, 1.0)
        step(ctx, 0.0)
      end)

    moved = heal(ctx, 3, fn -> step(ctx, 1.0) end)

    assert moved > 0
    assert_in_delta still / moved, 0.7841 / 0.5341, 0.15
    assert_in_delta back / moved, 1.0, 0.1
  end

  test "a cast stopped by its player leaves no bonus for the next one", ctx do
    cast(ctx.zone, ctx.player, {:spell4, @strike}, ctx.mob, 1)
    Process.sleep(300)
    assert [id] = Map.keys(zone_state(ctx.zone).player_info[ctx.player].caster.pending)
    Instance.stop_cast(ctx.zone, ctx.player, id)
    assert zone_state(ctx.zone).player_info[ctx.player].caster.pending == %{}
    Process.sleep(1_500)
    assert creature(ctx.zone, ctx.mob).entity.health == 100_000_000

    moved = strike(ctx, 2, fn -> step(ctx, 0.5) end)
    still = strike(ctx, 3)
    assert moved > 0
    assert_in_delta still / moved, 0.9107 / 0.5628, 0.15
  end
end
