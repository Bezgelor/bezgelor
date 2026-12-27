defmodule BezgelorWorld.Handler.CharacterRenameHandlerTest do
  @moduledoc """
  ClientCharacterRename (0x0786), the Rename Character entry of the character screen's Account
  Services window. The screen waits for ServerCharacterRenameResult (0x014B): with no answer it
  stays unresponsive, which is what a bought Character Rename Token led to.

  The request goes through the handler the world registers for the opcode, as a connection's
  dispatch finds it.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, Characters}
  alias BezgelorProtocol.{PacketReader, PacketRegistry, PacketWriter}
  alias BezgelorWorld.WorldManager

  # AccountCurrencyType 3: one is granted by the Character Rename Token (AccountItem 31).
  @rename_token 3

  @ok 0x12
  @failed 0x0D
  @invalid_name 0x0F
  @name_taken 0x10
  @no_currency 0x13
  @character_online 0x2B

  setup do
    {account, character} =
      account_with_character(%{name: "Oldname#{System.unique_integer([:positive])}"})

    {:ok,
     account: account, character: character, state: %{session_data: %{account_id: account.id}}}
  end

  defp tokens(account, n),
    do: {:ok, _} = AccountCurrencies.add(account.id, @rename_token, n, "test")

  defp tokens_left(account), do: AccountCurrencies.balance(account.id, @rename_token)
  defp name_of(character), do: Characters.get_character(character.id).name
  defp fresh_name, do: "Newname#{System.unique_integer([:positive])}"

  # What the client's pack function writes: the character id (64 bits) and the name.
  defp request(character_id, name) do
    PacketWriter.new()
    |> PacketWriter.write_bits(character_id, 64)
    |> PacketWriter.write_wide_string(name)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp rename(state, character_id, name) do
    handler = PacketRegistry.lookup(:client_character_rename)

    assert handler,
           "no handler is registered for ClientCharacterRename: the character screen gets no answer"

    handler.handle(request(character_id, name), state)
  end

  # The answer as the client reads it: result (6 bits), character id (64 bits), name.
  defp result(packets) do
    assert {:server_character_rename_result, payload} = List.last(packets)
    reader = PacketReader.new(payload)
    {:ok, code, reader} = PacketReader.read_bits(reader, 6)
    {:ok, id, reader} = PacketReader.read_bits(reader, 64)
    {:ok, name, _reader} = PacketReader.read_wide_string(reader)
    %{code: code, character_id: id, name: name}
  end

  defp refused(state, character_id, name) do
    assert {:reply_multi_world_encrypted, packets, ^state} = rename(state, character_id, name)
    assert [{:server_character_rename_result, _}] = packets
    result(packets)
  end

  test "with a token: the character has the new name, the token is spent, the screen is told both",
       ctx do
    tokens(ctx.account, 1)
    name = String.pad_trailing(fresh_name(), 29, "a")

    assert {:reply_multi_world_encrypted, packets, state} =
             rename(ctx.state, ctx.character.id, name)

    assert state == ctx.state

    assert result(packets) == %{code: @ok, character_id: ctx.character.id, name: name}
    assert name_of(ctx.character) == name
    assert tokens_left(ctx.account) == 0

    # The balance comes before the result: the Account Services window redraws its count of
    # rename tokens on the result's event.
    assert [{:server_account_currency_set, set}, {:server_character_rename_result, _}] = packets
    reader = PacketReader.new(set)
    {:ok, 1, reader} = PacketReader.read_bits(reader, 32)
    {:ok, @rename_token, reader} = PacketReader.read_bits(reader, 5)
    assert {:ok, 0, _} = PacketReader.read_bits(reader, 64)
  end

  test "a second rename needs a second token", ctx do
    tokens(ctx.account, 1)
    first = fresh_name()
    assert {:reply_multi_world_encrypted, _, _} = rename(ctx.state, ctx.character.id, first)

    assert %{code: @no_currency} = refused(ctx.state, ctx.character.id, fresh_name())
    assert name_of(ctx.character) == first
  end

  test "without a token: refused, the name stays", ctx do
    assert %{code: @no_currency, character_id: id, name: name} =
             refused(ctx.state, ctx.character.id, fresh_name())

    assert id == ctx.character.id
    assert name == ctx.character.name
    assert name_of(ctx.character) == ctx.character.name
  end

  test "a name another character has: refused, whatever its case, and the token is kept", ctx do
    tokens(ctx.account, 1)

    other =
      create_character!(create_account().id, %{name: "Taken#{System.unique_integer([:positive])}"})

    assert %{code: @name_taken} = refused(ctx.state, ctx.character.id, String.upcase(other.name))
    assert name_of(ctx.character) == ctx.character.name
    assert tokens_left(ctx.account) == 1
  end

  test "the name the character has now: refused, the token is kept", ctx do
    tokens(ctx.account, 1)

    assert %{code: @name_taken} = refused(ctx.state, ctx.character.id, ctx.character.name)
    assert tokens_left(ctx.account) == 1
  end

  test "a name character creation would refuse: refused, the token is kept", ctx do
    tokens(ctx.account, 1)

    for bad <- [
          "Ab",
          "1Digit First",
          "Double  Space",
          " Leading",
          "Bad_Chars!",
          String.duplicate("a", 30),
          ""
        ] do
      assert %{code: @invalid_name} = refused(ctx.state, ctx.character.id, bad),
             "accepted #{inspect(bad)}"
    end

    assert name_of(ctx.character) == ctx.character.name
    assert tokens_left(ctx.account) == 1
  end

  test "another account's character: refused, nothing changes", ctx do
    tokens(ctx.account, 1)
    {_other_account, theirs} = account_with_character()

    assert %{code: @failed, character_id: id} = refused(ctx.state, theirs.id, fresh_name())
    assert id == theirs.id
    assert name_of(theirs) == theirs.name
    assert tokens_left(ctx.account) == 1
  end

  test "an id no character can have (the message carries 64 bits): refused", ctx do
    tokens(ctx.account, 1)

    assert %{code: @failed, name: ""} = refused(ctx.state, 0xFFFF_FFFF_FFFF_FFFF, fresh_name())
    assert tokens_left(ctx.account) == 1
  end

  test "a deleted character: refused", ctx do
    tokens(ctx.account, 1)
    {:ok, _} = Characters.delete_character(ctx.account.id, ctx.character.id)

    assert %{code: @failed} = refused(ctx.state, ctx.character.id, fresh_name())
    assert tokens_left(ctx.account) == 1
  end

  test "a character that is in the world: refused, the token is kept", ctx do
    tokens(ctx.account, 1)
    other_session = spawn_link(fn -> Process.sleep(:infinity) end)

    :ok =
      WorldManager.register_session(
        ctx.account.id,
        ctx.character.id,
        ctx.character.name,
        other_session
      )

    on_exit(fn -> WorldManager.unregister_session(ctx.account.id, other_session) end)

    assert %{code: @character_online} = refused(ctx.state, ctx.character.id, fresh_name())
    assert name_of(ctx.character) == ctx.character.name
    assert tokens_left(ctx.account) == 1
  end

  test "from a session that is in the world: no answer and no change", ctx do
    tokens(ctx.account, 1)
    state = put_in(ctx.state, [:session_data, :in_world], true)

    assert {:ok, ^state} = rename(state, ctx.character.id, fresh_name())
    assert name_of(ctx.character) == ctx.character.name
    assert tokens_left(ctx.account) == 1
  end

  test "without an account: an error, as for the other character screen requests" do
    assert {:error, :not_authenticated} = rename(%{session_data: %{}}, 1, "Some Name")
  end

  test "a request cut short is an error", ctx do
    handler = PacketRegistry.lookup(:client_character_rename)
    assert handler
    assert {:error, _} = handler.handle(<<1, 2, 3>>, ctx.state)
  end

  for kind <- [:selection, :visit] do
    test "a #{kind} without a chat session keeps the name until released", ctx do
      tokens(ctx.account, 1)

      entry = %{
        account_id: ctx.account.id,
        character_id: ctx.character.id,
        character: ctx.character,
        map_entry_ref: make_ref(),
        spawn_location: %{world_id: 1},
        instance_id: 1
      }

      :ok = WorldManager.track_entry(unquote(kind), entry)
      refute WorldManager.get_session_by_character(ctx.character.id)
      name = fresh_name()

      try do
        assert %{code: @character_online} = refused(ctx.state, ctx.character.id, name)
        assert name_of(ctx.character) == ctx.character.name
        assert tokens_left(ctx.account) == 1
      after
        WorldManager.release_entry(unquote(kind), entry)
      end

      assert {:reply_multi_world_encrypted, packets, _} =
               rename(ctx.state, ctx.character.id, name)

      assert %{code: @ok, name: ^name} = result(packets)
      assert tokens_left(ctx.account) == 0
    end
  end
end
