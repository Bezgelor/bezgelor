defmodule BezgelorWorld.Spell.PartyTravelTest do
  use ExUnit.Case, async: false

  alias BezgelorCore.EntityId
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.Prerequisite

  # A world change alternates one character's unit id independently of all others.
  setup do
    originals = for id <- [1, 4401, 4402], do: {id, EntityId.player(id)}
    {:ok, group} = Groups.form_group([4401, 4402], 4401)

    on_exit(fn ->
      for {id, guid} <- originals, EntityId.player(id) != guid, do: EntityId.next_player(id)
      for id <- [4402, 4401], do: Groups.leave_group(id, group)
      Groups.sync()
    end)

    :ok
  end

  test "party spells still recognize both players when either one travels" do
    check_party()
    EntityId.next_player(4401)
    check_party()
    EntityId.next_player(4402)
    check_party()
    EntityId.next_player(4401)
    check_party()
  end

  test "another character changing worlds cannot change party spell eligibility" do
    check_party()
    EntityId.next_player(1)
    check_party()
  end

  defp check_party do
    a = player(4401)
    b = player(4402)
    stranger = player(4403)
    assert Prerequisite.met?(14_680, b, a)
    assert Prerequisite.met?(14_680, a, b)
    refute Prerequisite.met?(14_680, stranger, a)
    refute Prerequisite.met?(14_680, b, stranger)
    refute Prerequisite.met?(14_680, %{guid: EntityId.build(:creature, 4402)}, a)
  end

  defp player(id), do: %{type: :player, guid: EntityId.player(id)}
end
