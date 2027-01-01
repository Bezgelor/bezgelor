defmodule BezgelorWorld.Social.PresenceTest do
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorWorld.Social.{Presence, Tables}
  alias BezgelorWorld.SocialCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  defp login(character) do
    pid = SocialCase.login(character)

    on_exit(fn ->
      SocialCase.logout(character, pid)
      Process.exit(pid, :shutdown)
    end)

    pid
  end

  test "an account keeps both characters through a move and loses only the one that leaves" do
    {account, first} = account_with_character()
    second = create_character!(account.id)
    {other, third} = account_with_character()
    one = login(first)
    two = login(second)
    login(third)

    Presence.online(%{Presence.get(first.id) | world_id: 51})
    Presence.level_changed(first.id, 17)
    SocialCase.settle()

    assert Enum.sort(:ets.lookup(Tables.table(:presence_accounts), account.id)) ==
             Enum.sort([{account.id, first.id}, {account.id, second.id}])

    assert Enum.sort(Presence.by_account(account.id)) ==
             Enum.sort([Presence.get(first.id), Presence.get(second.id)])

    assert Presence.by_account(other.id) == [Presence.get(third.id)]
    SocialCase.logout(first, one)
    assert [%{connection: ^two}] = Presence.by_account(account.id)
    SocialCase.logout(second, two)
    assert Presence.by_account(account.id) == []
    assert :ets.lookup(Tables.table(:presence_accounts), account.id) == []
  end

  test "a late logout cannot remove a new connection and its eventual disconnect clears the index" do
    {account, character} = account_with_character()
    previous = login(character)
    current = login(character)
    SocialCase.logout(character, previous)
    assert [%{connection: ^current}] = Presence.by_account(account.id)

    Process.exit(current, :shutdown)
    wait_until(fn -> not Presence.online?(character.id) end)
    SocialCase.settle()
    assert Presence.by_account(account.id) == []
    assert :ets.lookup(Tables.table(:presence_accounts), account.id) == []
  end

  test "an outdated account link cannot expose another account's character" do
    {account, character} = account_with_character()
    login(character)
    other = create_account()
    table = Tables.table(:presence_accounts)
    stale = {other.id, character.id}
    on_exit(fn -> :ets.delete_object(table, stale) end)
    :ets.insert(table, stale)
    assert Presence.by_account(other.id) == []
    assert Presence.by_account(account.id) == [Presence.get(character.id)]
  end
end
