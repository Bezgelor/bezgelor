defmodule BezgelorDb.RunFeedTest do
  @moduledoc "Characters as the feed of runs knows them: the lasting ids, anonymous ones, renamed ones, and a player's runs (BezgelorDb.RunFeed)."
  use BezgelorDb.DataCase, async: true

  alias BezgelorDb.{Accounts, Characters, Guilds, RunFeed}

  setup do
    {:ok, a: character("Alpha"), b: character("Beta")}
  end

  defp character(prefix, account_id \\ nil) do
    n = System.unique_integer([:positive])

    account_id =
      account_id || elem(Accounts.create_account("runfeed#{n}@test.com", "password123"), 1).id

    realm = List.first(BezgelorDb.Realms.list_realms())

    suffix =
      n |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    attrs = %{
      name: prefix <> suffix,
      sex: 0,
      race: 1,
      class: 1,
      level: 20,
      realm_id: realm.id,
      faction_id: 166,
      world_id: 1,
      world_zone_id: 100
    }

    {:ok, character} = Characters.create_character(account_id, attrs)
    character
  end

  defp guild(leader, type \\ 1) do
    ranks =
      for {i, name} <- [{0, "Leader"}, {1, "Council"}, {9, "Member"}],
          do: %{
            index: i,
            name: name,
            permissions: 0x800,
            bank_permissions: 0,
            money_withdrawal_limit: 0,
            repair_limit: 0
          }

    {:ok, guild} =
      Guilds.create(%{
        type: type,
        name: "Sample #{type} #{leader.id}",
        leader_id: leader.id,
        ranks: ranks,
        data: %{motd: "", background_part_id: 4}
      })

    guild
  end

  # What readers of the feed still have to hear: `%{who => name}`.
  defp untold, do: Map.new(RunFeed.untold(), &{&1.who, &1.name})
  defp tell_all, do: Enum.each(RunFeed.untold(), &RunFeed.told/1)
  defp anonymous(c, on? \\ true), do: RunFeed.set_anonymous(c.account_id, c.id, on?)
  defp person(c), do: RunFeed.people([c.id])[c.id]

  test "every character has a name, a guild, and an id of its own that stays the same", %{
    a: a,
    b: b
  } do
    guild = guild(a)
    # (a circle is no guild)
    guild(b, 2)
    second = character("Second", a.account_id)
    assert %{} = people = RunFeed.people([a.id, b.id, second.id])
    %{account_id: account, who: who, name: name, guild: g} = people[a.id]
    assert {account, name, g.id, g.name} == {a.account_id, a.name, guild.id, guild.name}
    assert people[second.id].who != who, "nobody can tell that two characters are one player's"
    refute Map.has_key?(people[second.id], :guild)
    refute Map.has_key?(people[b.id], :guild)
    assert {:ok, _} = Ecto.UUID.cast(who)
    assert person(a) == people[a.id]
    assert RunFeed.people([]) == %{}
    assert RunFeed.people([-1]) == %{}
    assert untold() == %{}
  end

  test "anonymous is one character: the id stays, the name is another and always the same one", %{
    a: a,
    b: b
  } do
    guild(a)
    second = character("Second", a.account_id)
    %{who: who} = person(a)
    person(second)

    :ok = anonymous(a)
    assert %{who: ^who, name: "Anonymous " <> number = name} = hidden = person(a)
    assert number =~ ~r/^\d{6}$/
    refute Map.has_key?(hidden, :guild)
    assert person(second).name == second.name
    assert untold() == %{who => name}
    :ok = anonymous(a)
    assert person(a) == hidden, "twice is once"
    tell_all()
    assert untold() == %{}

    # A new name in the game changes nothing.
    {:ok, _} = Characters.admin_rename(a, a.name <> "x")
    assert RunFeed.sweep() == 0
    assert person(a) == hidden

    :ok = anonymous(a, false)
    assert %{who: ^who, name: back, guild: %{}} = person(a)
    assert back == a.name <> "x"
    assert untold() == %{who => back}
    tell_all()
    :ok = anonymous(a)
    assert person(a) == hidden, "the same one as before"
    :ok = anonymous(a, false)
    assert untold() == %{}, "there and back before anybody heard of it"

    :ok = anonymous(b)
    assert person(b).name != name
    assert RunFeed.set_anonymous(b.account_id, a.id, true) == {:error, :not_found}
    assert RunFeed.set_anonymous(b.account_id, -1, true) == {:error, :not_found}
    assert person(a).name == back
  end

  test "anonymous before the first run: nobody ever hears the name", %{a: a} do
    :ok = anonymous(a)
    assert %{name: "Anonymous " <> _} = person(a)
    assert [%{told_name: told, name: name}] = RunFeed.untold()
    assert told == a.name and name != a.name
    assert [%{name: shown, feed: %{anonymous: true}}] = RunFeed.characters(a.account_id)
    assert shown == a.name, "the player sees which one it is"
  end

  test "a new character of somebody whose others are all anonymous starts so too", %{a: a} do
    :ok = anonymous(a)
    second = character("Second", a.account_id)
    assert %{name: "Anonymous " <> _} = person(second)
    assert person(second).name != person(a).name
    assert not Enum.any?(RunFeed.untold(), &(&1.character_id == second.id))
    :ok = anonymous(second, false)
    assert person(second).name == second.name
    third = character("Third", a.account_id)
    assert person(third).name == third.name
    # (a deleted one does not count)
    lone = character("Lone")
    person(lone)
    {:ok, _} = Characters.delete_character(lone.account_id, lone.id)
    RunFeed.sweep()
    next = character("Next", lone.account_id)
    assert person(next).name == next.name
  end

  test "one anonymous character takes no other along that nobody had asked for yet", %{a: a} do
    second = character("Second", a.account_id)
    :ok = anonymous(a)
    assert %{name: "Anonymous " <> _} = person(a)
    assert person(second).name == second.name
  end

  test "a closed account and a deleted character are anonymous from then on", %{a: a, b: b} do
    people = RunFeed.people([a.id, b.id])
    other = character("Other")
    person(other)
    {:ok, _} = a.account_id |> Accounts.get_by_id() |> Accounts.soft_delete_account()
    {:ok, _} = Characters.delete_character(b.account_id, b.id)
    # (also for a run that asks before the sweep)
    assert %{name: "Anonymous " <> _} = person(a)
    assert RunFeed.sweep() == 1
    assert RunFeed.sweep() == 0
    assert %{} = told = untold()
    assert Enum.sort(Map.keys(told)) == Enum.sort([people[a.id].who, people[b.id].who])
    assert Enum.all?(Map.values(told), &String.starts_with?(&1, "Anonymous "))
    assert person(other).name == other.name
    # (nobody asks for this one again, so only the sweep finds it)
    {:ok, _} = other.account_id |> Accounts.get_by_id() |> Accounts.soft_delete_account()
    assert RunFeed.sweep() == 1

    assert [%{name: "Anonymous " <> _}] =
             Enum.filter(RunFeed.untold(), &(&1.character_id == other.id))

    never = character("Never")
    {:ok, _} = Characters.delete_character(never.account_id, never.id)
    assert %{name: "Anonymous " <> _} = person(never)
    assert RunFeed.set_anonymous(b.account_id, b.id, false) == {:error, :not_found}
    assert RunFeed.characters(b.account_id) == []
  end

  test "a character with a new name is told of once", %{a: a, b: b} do
    %{who: who} = RunFeed.people([a.id, b.id])[a.id]
    never = character("Never")
    {:ok, _} = Characters.admin_rename(never, "Neverseen")
    {:ok, a2} = Characters.admin_rename(a, a.name <> "x")
    assert RunFeed.sweep() == 1
    assert untold() == %{who => a.name <> "x"}
    [row] = RunFeed.untold()
    # Renamed again before that was written: the second name is still to be told.
    {:ok, _} = Characters.admin_rename(a2, a.name <> "y")
    assert RunFeed.sweep() == 1
    :ok = RunFeed.told(row)
    assert untold() == %{who => a.name <> "y"}
    tell_all()
    assert {RunFeed.sweep(), untold()} == {0, %{}}
  end

  test "after the feed was lost, who is anonymous is told again", %{a: a, b: b} do
    people = RunFeed.people([a.id, b.id])
    :ok = anonymous(a)
    tell_all()
    :ok = RunFeed.tell_again()
    assert untold() == %{people[a.id].who => person(a).name}
  end

  test "an anonymous player's runs stay on their own list", %{a: a, b: b} do
    id = Ecto.UUID.generate()

    :ok =
      RunFeed.put_run(%{
        id: id,
        world_id: 382,
        place: "Stormtalon's Lair",
        difficulty: "normal",
        started_at: ~U[2026-12-30 20:00:00.123Z],
        account_ids: [a.account_id, b.account_id],
        leader_account_id: a.account_id
      })

    :ok = anonymous(a)
    assert [%{id: ^id, public: false} = run] = RunFeed.runs(a.account_id)
    assert RunFeed.may_publish?(run, a.account_id, true)
  end

  test "who may make a run public, and who may take it back", %{a: a, b: b} do
    id = Ecto.UUID.generate()

    :ok =
      RunFeed.put_run(%{
        id: id,
        world_id: 382,
        place: "P",
        difficulty: "normal",
        started_at: DateTime.utc_now(),
        account_ids: [a.account_id],
        leader_account_id: a.account_id
      })

    :ok =
      RunFeed.put_run(%{
        id: id,
        world_id: 382,
        place: "P",
        difficulty: "normal",
        started_at: DateTime.utc_now(),
        account_ids: [a.account_id, b.account_id],
        leader_account_id: b.account_id
      })

    run = RunFeed.run(id)
    assert Enum.sort(run.account_ids) == Enum.sort([a.account_id, b.account_id])
    stranger = character("Other").account_id

    assert for(
             {who, on?} <- [{a, true}, {a, false}, {b, true}, {b, false}],
             do: RunFeed.may_publish?(run, who.account_id, on?)
           ) == [false, true, true, true]

    refute RunFeed.may_publish?(run, stranger, true) or RunFeed.may_publish?(run, stranger, false)
    :ok = RunFeed.set_public(run, true)
    assert RunFeed.run(id).public
    assert RunFeed.run("nope") == nil
  end
end
