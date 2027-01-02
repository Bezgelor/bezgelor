defmodule BezgelorWorld.Spell.LateRowAsksJumpTest do
  @moduledoc """
  A row that asks for a jump (Prerequisite type 86) and lands later than its cast (a missile, a swing, the row's own
  delay) is asked it when it lands: `Spell.Caster` puts `{:if_jumping, guid, jumping?}` ahead of what it does, and the
  zone answers (`test/combat/jump_avoids_hits_test.exs`).

  No swing of the client's tables has such a row, so a yeti's (33251, its blow 533 ms in) is given the prerequisite.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Zone.Jump

  @swing 33_251
  # Its damage row for a caster of Creature2Difficulty 1.
  @swing_row 184_751
  @yeti_display 22_384
  @blow_ms 533
  # NotEqual, Equal.
  @not_jumping 12_848
  @jumping 13_876

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @victim 0x2000_0001

  defp victim(jump) do
    %{
      guid: @victim,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 6,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 6),
      alive?: true,
      class: 4,
      race: 1,
      sex: 0,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      jump: jump
    }
  end

  defp yeti(display) do
    at = Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 2.0)

    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: at,
      rotation: {Telegraph.angle_to(at, @pos), 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 6,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: %{35 => 100.0},
      alive?: true,
      vitals: %{},
      creature_difficulty: 1,
      display_info: display
    }
  end

  # What the swing's damage row, with `prerequisite` on its target, does to a player: its actions.
  defp swing(prerequisite, jump, display \\ @yeti_display) do
    {:ok, spell} = Store.get(:spells, @swing)
    {:ok, row} = Store.get(:spell4_effects, @swing_row)
    row = Map.put(row, :prerequisiteIdTargetApply, prerequisite)
    target = %{unit: victim(jump), flags: row.targetFlags, effects: []}

    world = %{
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        low, _high -> low
      end,
      effect_id: fn -> 1 end
    }

    {_targets, actions, _proxies} =
      Caster.run_effect(row, spell, yeti(display), {[target], [], []}, world)

    actions
  end

  defp impacts(actions), do: for({:impact, ms, @victim, landed, _} <- actions, do: {ms, landed})
  defp damage(actions), do: for({:damage, @victim, _, _} = hit <- actions, do: hit)

  test "the swing is under way whether its target is in a jump at the cast or not, and asks at the blow" do
    for jump <- [nil, Jump.started()] do
      actions = swing(@not_jumping, jump)
      assert damage(actions) == []
      assert [{@blow_ms, [{:if_jumping, @victim, false} | landed]}] = impacts(actions)
      assert [_ | _] = damage(landed)
    end
  end

  test "a row that wants the jump asks the opposite" do
    for jump <- [nil, Jump.started()] do
      assert [{@blow_ms, [{:if_jumping, @victim, true} | _]}] = impacts(swing(@jumping, jump))
    end
  end

  test "a row that asks for no jump carries no question" do
    assert [{@blow_ms, landed}] = impacts(swing(0, Jump.started()))
    assert [_ | _] = damage(landed)
    refute Enum.any?(landed, &match?({:if_jumping, _, _}, &1))
  end

  test "a swing that lands with its cast (a model without a blow) is asked there" do
    assert [_ | _] = damage(swing(@not_jumping, nil, nil))
    assert swing(@not_jumping, Jump.started(), nil) == []
  end
end
