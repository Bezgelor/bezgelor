defmodule BezgelorWorld.Spell.LateralSliceTest do
  @moduledoc """
  Lateral Slice (Spell4 66010) strikes in sixteen steps under one drawn lane. A hidden square goes from the middle to one
  side, back and to the other side, twice; the squares lie side by side, so a player who stands still is on those of one
  place only, on a seam too. A step back or a step past the enemy leads out of all of them.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @slice 66_010
  # {spell, hits in the middle, hits to either side}: seven squares, or twice seven. The drawn lane of the first step is one more.
  @all [
    {34_150, 4, 3},
    {35_569, 4, 3},
    {35_570, 7, 5},
    {35_571, 7, 5},
    {41_256, 4, 3},
    {66_007, 4, 3},
    {66_008, 4, 3},
    {66_009, 7, 5},
    {66_010, 7, 5},
    {66_171, 4, 3}
  ]
  @hidden Enum.concat(109..115, 628..634)
  # The drawn lane: 635, or 116 of the same size and place.
  @lanes [635, 116]
  @player 0x2000_0001
  @beside 0x2000_0002
  @at {812.4, 31.0, -1_290.7}
  @yaw 0.9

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

  test "the rows: hidden squares side by side, one a step, under one drawn lane, in all ten spells" do
    for {spell, _, _} <- @all do
      {hidden, drawn} =
        spell
        |> Store.get_spell4_telegraphs()
        |> Enum.split_with(&(Bitwise.band(&1.telegraphDamageFlags, 0x40) != 0))

      ids = Enum.map(hidden, & &1.id)
      assert Enum.sort(ids) in [@hidden, Enum.to_list(109..115)], "#{spell}: #{inspect(ids)}"
      assert [%{id: lane, param00: 11.5, param02: 1.5, zPositionOffset: 2.5}] = drawn
      assert lane in @lanes

      for td <- hidden do
        assert {td.damageShapeEnum, td.param00, td.param02, td.zPositionOffset} ==
                 {2, 4.0, 2.0, 2.5}

        assert (Map.get(td, :xPositionOffset) || 0.0) in [0, 0.0, 4.0, -4.0]
      end

      steps = Enum.map(hidden ++ drawn, & &1.phaseFlags)
      assert Enum.uniq(steps) == steps, "#{spell}: two rows in one step"
    end
  end

  test "no other spell has these rows" do
    spells =
      for %{telegraphDamageId: row, spell4Id: spell} <- Store.list(:spell4_telegraphs),
          row in @hidden,
          uniq: true,
          do: spell

    assert Enum.sort(spells) == Enum.map(@all, &elem(&1, 0))
  end

  # (the first step hits with the drawn lane; one step has no area at all)
  test "who stands still takes 7 hits in the middle and 5 to either side, and never more on a seam" do
    for side <- [0.0, 1.0, -1.0, 1.6, -1.6, 1.9, -1.9],
        do: assert(length(struck(2.5, side)) == 7, "#{side} m aside")

    for side <- [2.1, -2.1, 2.4, -2.4, 3.0, -3.0, 5.0, -5.0],
        do: assert(length(struck(2.5, side)) == 5, "#{side} m aside")

    for side <- [2.0, -2.0], do: assert(length(struck(2.5, side)) in [5, 7], "#{side} m aside")
  end

  # No strip of the drawn lane (11.5 m wide, 1.75 to 3.25 m ahead) is left out, and none is struck by two squares of a kind.
  for {spell, middle, side} <- @all do
    test "#{spell}: over the whole width of the lane, every quarter of a metre, the squares of one place strike" do
      {spell, middle, side} = {unquote(spell), unquote(middle), unquote(side)}

      for quarter <- -23..23, along <- [1.75, 2.5, 3.24] do
        aside = quarter / 4
        n = length(struck(along, aside, spell))

        expected =
          cond do
            abs(aside) < 2.0 -> [middle]
            abs(aside) > 2.0 -> [side]
            true -> [middle, side]
          end

        assert n in expected,
               "#{aside} m aside, #{along} m ahead: #{n} hits, not #{inspect(expected)}"
      end
    end
  end

  test "a step back and a step past the enemy lead out of it" do
    for {along, side} <- [
          {4.0, 0.0},
          {4.0, 2.0},
          {4.0, -4.0},
          {0.5, 0.0},
          {0.5, 2.0},
          {-1.5, 0.0},
          {2.5, 7.0},
          {2.5, -7.0}
        ] do
      assert struck(along, side) == [], "#{along} m ahead, #{side} m aside"
    end
  end

  # The ninth step of 66010 (2,000 ms after the cast began) has no square. The unit the attack is cast at was struck in it
  # all the same, wherever it stood.
  test "the unit it is cast at takes what a player beside it takes, and nothing in the step without a square" do
    for {spell, middle, _} <- @all do
      target = struck(2.5, 0.0, spell)
      assert length(target) == middle, "#{spell}: the target takes #{inspect(target)}"
      assert struck(2.5, 0.0, spell, @beside) == target, "#{spell}: a player beside the target"
      assert struck(4.0, 0.0, spell) == [], "#{spell}: the target has stepped back"
    end
  end

  test "the first hit comes half a second after the cast begins, at the earliest" do
    assert hd(struck(2.5, 0.0)) >= 500
  end

  # When (ms after the cast began) one cast strikes a player who stands there and does not move: the unit it is cast at, or
  # (`target` is `@beside`) one next to that unit.
  defp struck(along, side, spell \\ @slice, target \\ @player) do
    ahead = Telegraph.point_for_telegraph(@at, @yaw + :math.pi() / 2, along)
    place = Telegraph.point_for_telegraph(ahead, @yaw + :math.pi(), side)
    units = [@enemy, player(place), %{player(place) | guid: @beside}]
    cast = %{spell4_id: spell, target_id: target, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), cast, @enemy, 0)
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
