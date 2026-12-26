defmodule BezgelorDb.CharacterBuffsTest do
  @moduledoc "The persistent buffs of a character between a logout and the next login (migration 20261224080000)."
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.{CharacterBuffs, Repo, WriteBehind}
  alias BezgelorDb.Schema.{Character, CharacterBuff}

  @moduletag no_client_data: :database

  @flask %{spell4_id: 52_848, stacks: 1, rows: %{125_147 => 14_000_000}}
  @toy %{spell4_id: 88_394, stacks: 2, rows: %{231_572 => nil}}

  test "kept in their order until the next write" do
    {_account, character} = account_with_character()
    assert CharacterBuffs.get(character.id) == []
    assert :ok = CharacterBuffs.put(character.id, [@toy, @flask])
    assert [%{away_ms: away}, _] = kept = CharacterBuffs.get(character.id)
    assert away in 0..5_000
    assert Enum.map(kept, &Map.delete(&1, :away_ms)) == [@toy, @flask]
    # They stay for a server that crashes, until the next write.
    assert [_, _] = CharacterBuffs.get(character.id)
    CharacterBuffs.put(character.id, [])
    assert CharacterBuffs.get(character.id) == []
  end

  test "a later write's take the place of the earlier ones; another character's stay" do
    {_account, character} = account_with_character()
    {_account, other} = account_with_character()
    CharacterBuffs.put(other.id, [@toy])
    CharacterBuffs.put(character.id, [@toy, @flask])
    WriteBehind.flush(character.id)
    CharacterBuffs.put(character.id, [@flask])
    assert [%{spell4_id: 52_848}] = CharacterBuffs.get(character.id)
    assert [%{spell4_id: 88_394}] = CharacterBuffs.get(other.id)
  end

  describe "a mount licence, for a server that goes back a release and forward again" do
    test "of the older release: with the time it has left, one that ran out not" do
      {rider, late} = {rider(), rider()}
      older(rider, 77_503, 3_600)
      older(late, 77_503, -5)

      assert [%{spell4_id: 77_503, stacks: 1, rows: %{202_577 => left}, away_ms: away}] =
               CharacterBuffs.get(rider.id)

      assert_in_delta left, 3_600_000, 2_000
      assert away < 5_000
      assert CharacterBuffs.get(late.id) == []
      assert columns(late) == {nil, nil}
    end

    test "is taken over once: its time then stands still over a logout" do
      rider = rider()
      older(rider, 80_223, 3_600)
      assert [%{rows: %{212_115 => left}}] = CharacterBuffs.get(rider.id)
      hours_pass(rider, 2)
      assert [%{spell4_id: 80_223, rows: %{212_115 => ^left}}] = CharacterBuffs.get(rider.id)
    end

    test "bought under this release is in the older one's columns, and gone from them with its buff" do
      rider = rider()
      put(rider, [@flask, %{spell4_id: 77_503, stacks: 1, rows: %{202_577 => 7_200_000}}])
      assert {77_503, until} = columns(rider)
      assert_in_delta DateTime.diff(until, DateTime.utc_now()), 7_200, 3
      # Not used under the older release: here it is as it was.
      assert [%{spell4_id: 52_848}, %{spell4_id: 77_503, rows: %{202_577 => 7_200_000}}] =
               CharacterBuffs.get(rider.id)

      put(rider, [@flask])
      assert columns(rider) == {nil, nil}
      assert [%{spell4_id: 52_848}] = CharacterBuffs.get(rider.id)
    end

    test "used under the older release has the time that one left it" do
      for {left, kept} <- [{1_800, [77_505]}, {-60, []}] do
        rider = rider()
        put(rider, [@flask, %{spell4_id: 77_503, stacks: 1, rows: %{202_577 => 7_200_000}}])
        older(rider, 77_505, left)
        assert [%{spell4_id: 52_848} | licence] = CharacterBuffs.get(rider.id)
        assert Enum.map(licence, & &1.spell4_id) == kept
        for %{rows: %{202_579 => ms}} <- licence, do: assert_in_delta(ms, left * 1_000, 2_000)
      end
    end

    # It puts the licence on again for the time until the same moment, with the "Buff Only" spell.
    test "used there until the same moment counts as used, too" do
      rider = rider()
      put(rider, [%{spell4_id: 77_503, stacks: 1, rows: %{202_577 => 7_200_000}}])
      hours_pass(rider, 1)
      Repo.query!("UPDATE characters SET rental_mount_spell = 77505 WHERE id = $1", [rider.id])
      assert [%{spell4_id: 77_505, rows: %{202_579 => left}}] = CharacterBuffs.get(rider.id)
      assert_in_delta left, 3_600_000, 3_000
      # Taken over, it is this release's again.
      assert {77_503, _} = columns(rider)
      assert [%{rows: %{202_579 => ^left}}] = CharacterBuffs.get(rider.id)
    end

    test "bought under the older release takes the place of the one before" do
      rider = rider()
      put(rider, [%{spell4_id: 77_503, stacks: 1, rows: %{202_577 => 60_000}}, @toy])
      older(rider, 77_357, 7_200)

      assert [%{spell4_id: 88_394}, %{spell4_id: 77_357, rows: %{202_173 => left}}] =
               CharacterBuffs.get(rider.id)

      assert_in_delta left, 7_200_000, 2_000
    end

    defp rider, do: elem(account_with_character(), 1)

    defp put(character, buffs) do
      CharacterBuffs.put(character.id, buffs)
      WriteBehind.flush(character.id)
    end

    # What the older release writes.
    defp older(character, spell4_id, seconds) do
      until = DateTime.utc_now() |> DateTime.add(seconds) |> DateTime.truncate(:second)
      set(character, rental_mount_spell: spell4_id, rental_mount_until: until)
    end

    defp columns(character) do
      %{rental_mount_spell: spell4_id, rental_mount_until: until} = Repo.reload!(character)
      {spell4_id, until}
    end

    defp hours_pass(character, hours) do
      {_, until} = columns(character)
      set(character, rental_mount_until: DateTime.add(until, -hours, :hour))
      [row] = Repo.all(from(b in CharacterBuff, where: b.character_id == ^character.id))
      kept_at = DateTime.add(row.kept_at, -hours, :hour)
      Repo.update_all(from(b in CharacterBuff, where: b.id == ^row.id), set: [kept_at: kept_at])
    end

    defp set(character, values),
      do: Repo.update_all(from(c in Character, where: c.id == ^character.id), set: values)
  end

  test "they go with the character" do
    {_account, character} = account_with_character()
    CharacterBuffs.put(character.id, [@flask])
    WriteBehind.flush(character.id)
    Repo.delete!(character)
    assert Repo.all(CharacterBuff) == []
    # A write that comes after does no harm.
    assert :ok = CharacterBuffs.put(character.id, [@flask])
    assert CharacterBuffs.get(character.id) == []
  end
end
