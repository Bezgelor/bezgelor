defmodule BezgelorWorld.RestedXpLoginTest do
  @moduledoc """
  The rest experience a character has after it is selected
  (`BezgelorProtocol.Handler.CharacterSelectHandler`), in the database and in the
  ServerPlayerCreate the client draws its experience bar from (#2432).
  """
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.Character
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.CharacterSelectHandler
  alias BezgelorWorld.Test.ModuleStub
  alias BezgelorWorld.Zone.InstanceSupervisor

  # A small real world without creature spawns.
  @world 625

  setup do
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
  end

  # The pool saved for a character of `level` that logs in `hours` after it left with `pool`.
  defp pool_after_login(level, pool, hours) do
    {account, character} = account_with_character()
    left = DateTime.utc_now() |> DateTime.add(-hours, :hour) |> DateTime.truncate(:second)

    Repo.update_all(from(c in Character, where: c.id == ^character.id),
      set: [
        level: level,
        rest_bonus_xp: pool,
        last_online: left,
        updated_at: left,
        world_id: @world,
        world_zone_id: 0
      ]
    )

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    assert {:reply_multi_world_encrypted, [_ | _], state} =
             CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    saved = Repo.get!(Character, character.id).rest_bonus_xp
    # what the session goes on with is what was saved
    assert state.session_data.character.rest_bonus_xp == saved
    saved
  end

  test "a level 50 character gains none in a day, and loses what earlier logins saved" do
    assert pool_after_login(50, 0, 10) == 0
    assert pool_after_login(50, 1_060_561_778, 10) == 0
    # (three days: more than the column holds, so the save failed)
    assert pool_after_login(50, 1_060_561_778, 72) == 0
  end

  test "a level 49 character still gains it, up to a level and a half" do
    assert_in_delta pool_after_login(49, 0, 10), 1_249_040, 200
    assert pool_after_login(49, 0, 72) == 3_747_120
  end

  # Issue #2309: the hook `rest_accrual`.
  test "a server module may keep the rest of the time away out of the pool; what is in it stays" do
    test = self()

    ModuleStub.install(
      filter: [
        rest_accrual: fn accrual ->
          send(test, {:accrual, accrual})
          %{accrual | amount: 0}
        end
      ]
    )

    assert pool_after_login(49, 700, 10) == 700
    assert_received {:accrual, %{source: :offline, level: 49, amount: amount}}
    assert_in_delta amount, 1_249_040, 200
  end
end
