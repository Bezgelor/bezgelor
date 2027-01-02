defmodule BezgelorWorld.Spell.EmptyStepTest do
  @moduledoc """
  Drawn attacks of creatures with a step that none of their shapes belongs to (`TelegraphRows.empty_step?/2`). The unit such
  an attack is cast at was struck in that step wherever it stood. It takes what a player on the same spot takes who is not
  the target, and nothing outside the shapes.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{CastMethod, Caster, TelegraphRows}

  @spells [
    {46_747, "Avatus's four swipes"},
    {46_752, "Avatus's four swipes"},
    {46_753, "Avatus's four swipes"},
    {46_754, "Avatus's four swipes"},
    {38_119, "Spore Bomb"},
    {38_431, "Spore Bomb"},
    {72_947, "Fire Wave"},
    {77_937, "Grinder"},
    {47_489, "Donuts"}
  ]
  @player 0x2000_0001
  @beside 0x2000_0002
  @at {812.4, 31.0, -1_290.7}
  @yaw 0.9
  # {metres from the caster, direction}: twelve directions, from right beside it to 25 m
  @places for r <- [1.0, 2.5, 6.0, 10.0, 16.0, 25.0], a <- 0..11, do: {r, a * :math.pi() / 6}

  @enemy %{
    guid: 0x4000_0100,
    type: :creature,
    entity_type: 0,
    position: @at,
    rotation: {@yaw, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 1264,
    level: 50,
    health: 1_000_000,
    max_health: 1_000_000,
    shield: 0,
    max_shield: 0,
    properties: %{35 => 1_000.0, 36 => 1_000.0},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  for {spell, name} <- @spells do
    test "#{name} (#{spell}) strikes its target only where it strikes a player who is not its target" do
      spell = unquote(spell)
      beside = Map.new(@places, &{&1, struck(spell, @beside, &1)})
      assert Enum.any?(beside, fn {_, hits} -> hits != [] end), "it strikes nobody anywhere"
      assert Enum.any?(beside, fn {_, hits} -> hits == [] end), "no place is outside it"

      for {place, hits} <- beside do
        assert struck(spell, @player, place) == hits,
               "#{inspect(place)}: the target takes #{inspect(struck(spell, @player, place))}, who is beside it #{inspect(hits)} (ms)"
      end
    end

    test "#{name} (#{spell}) has a step with damage and without a shape, and shapes in others" do
      rows = Store.get_spell4_telegraphs(unquote(spell))
      damage = for %{effectType: 8} = e <- Store.get_spell4_effects(unquote(spell)), do: e
      {:ok, spell4} = Store.get(:spells, unquote(spell))
      steps = for step <- CastMethod.schedule(spell4, 0).steps, step.phase >= 0, do: step.phase

      hurting = for s <- steps, Enum.any?(damage, &CastMethod.in_phase?(&1, s)), do: s
      covered = for s <- hurting, Enum.any?(rows, &CastMethod.in_phase?(&1, s)), do: s
      assert covered != [] and covered != hurting
      for s <- hurting -- covered, do: assert(TelegraphRows.empty_step?(unquote(spell), s))
    end
  end

  # {spell, name, [{metres straight ahead, when (ms) it strikes a player there}]}
  for {spell, name, places} <- [
        {44_449, "Ice Storm", [{1.0, [1_000, 2_000, 3_000, 4_000, 5_000, 6_000]}, {12.0, []}]},
        {66_388, "Pound to a Pulp", [{6.0, [200, 1_033, 1_866, 2_699, 3_532]}, {12.0, []}]},
        {54_406, "Lacerate",
         [{1.0, [500, 750, 1_000, 2_500, 2_750, 3_000, 4_500, 4_750, 5_000]}, {4.0, []}]},
        {43_469, "Upload",
         [{1.0, [1_000]}, {16.0, []}, {33.5, [6_000]}, {38.5, [6_000, 7_000]}, {42.0, []}]}
      ] do
    test "#{name} (#{spell}): the shape drawn last strikes on in a step without one, whoever stands in it and nobody else" do
      for {metres, hits} <- unquote(Macro.escape(places)), target <- [@player, @beside] do
        who = if target == @player, do: "the target", else: "who is beside the target"

        assert struck(unquote(spell), target, {metres, 0.0}) == hits,
               "#{metres} m ahead #{who} takes #{inspect(struck(unquote(spell), target, {metres, 0.0}))}, not #{inspect(hits)} (ms)"
      end
    end
  end

  # When (ms after the cast began) one cast strikes a player who stands there and does not move, cast at `target`.
  defp struck(spell, target, {metres, direction}) do
    place = Telegraph.point_for_telegraph(@at, @yaw + :math.pi() / 2 + direction, metres)
    units = [@enemy, player(place), %{player(place) | guid: @beside}]
    cast = %{spell4_id: spell, target_id: target, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), cast, @enemy, 0, world(units))
    [id] = Map.keys(caster.pending)
    run(caster, id, actions, 0, units)
  end

  defp run(caster, id, actions, now, units) do
    case for({:schedule, delay, ^id} <- actions, do: delay) do
      [delay | _] ->
        now = now + delay
        {caster, actions} = Caster.execute(caster, id, @enemy, now, world(units))
        List.duplicate(now, hits(actions)) ++ run(caster, id, actions, now, units)

      [] ->
        []
    end
  end

  # Damage to the player, landed now or held for the client's timing (`{:impact, ...}`).
  defp hits(actions) do
    Enum.sum(
      for action <- actions do
        case action do
          {:damage, @player, _, _} -> 1
          {:impact, _ms, @player, landed, _} -> hits(landed)
          _ -> 0
        end
      end
    )
  end

  defp player(position) do
    %{
      guid: @player,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 50_000_000,
      max_health: 50_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end
    }
  end
end
