defmodule BezgelorWorld.Housing.NeighboursTest do
  @moduledoc """
  Neighbour invites against the limit of both lists: the inviter's and the
  invited player's, as the invite is sent and again as it is accepted.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Housing, as: Db
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.{Invites, Neighbours}
  alias BezgelorWorld.WorldManager

  @full 11
  @accepted 16

  setup do
    old = Application.get_env(:bezgelor_world, :housing_neighbour_limit)
    Application.put_env(:bezgelor_world, :housing_neighbour_limit, 1)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :housing_neighbour_limit, old),
        else: Application.delete_env(:bezgelor_world, :housing_neighbour_limit)
    end)

    [a, b, c] = for _ <- 1..3, do: homeowner()
    {:ok, a: a, b: b, c: c}
  end

  # A character online, on an account of its own, with a residence. (The test process is every player's connection.)
  defp homeowner do
    {account, character} = account_with_character(%{level: 14})
    :ok = WorldManager.register_session(account.id, character.id, character.name, self())
    on_exit(fn -> WorldManager.unregister_session(account.id) end)
    {:ok, residence} = Housing.ensure_residence(character)
    %{character: character, rid: residence.id}
  end

  defp invite(from, to),
    do: Neighbours.invite(%{character: from.character}, to.character.name, nil)

  defp accept(who), do: Neighbours.respond(%{character: who.character}, true)
  defp link(x, y), do: :ok = Db.link(x.rid, x.character.id, y.rid, y.character.id)
  defp count(x), do: Db.neighbour_count(x.rid)

  test "an invite is refused when either list is full, by the name whose list it is", %{
    a: a,
    b: b,
    c: c
  } do
    link(b, c)
    name = b.character.name
    assert [%{result: @full, player_name: ^name}] = invite(a, b)
    assert [%{result: @full, player_name: ^name}] = invite(b, a)
    assert Invites.peek(b.character.id) == nil
  end

  test "an invite accepted once a list has filled up makes nobody a neighbour", %{
    a: a,
    b: b,
    c: c
  } do
    # The invited player's list fills up after the invite.
    assert [] = invite(a, b)
    link(b, c)
    name = b.character.name
    assert [%{result: @full, player_name: ^name}] = accept(b)
    assert {count(a), count(b)} == {0, 1}

    # The inviter's: c has room no more once b's link is there, so a is invited by b.
    :ok = Db.unlink(b.rid, b.character.id, c.rid, c.character.id)
    assert [] = invite(b, a)
    link(b, c)
    assert [%{result: @full, player_name: ^name}] = accept(a)
    assert {count(a), count(b)} == {0, 1}
  end

  test "with room in both lists an accepted invite makes them neighbours", %{a: a, b: b} do
    assert [] = invite(a, b)
    assert [%{result: @accepted} | _] = accept(b)
    assert {count(a), count(b)} == {1, 1}
  end
end
