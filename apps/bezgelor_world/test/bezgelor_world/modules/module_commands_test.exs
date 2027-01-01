defmodule BezgelorWorld.Modules.ModuleCommandsTest do
  @moduledoc """
  A server module's chat command (`/c word`), typed by a player: the chat handler hands the words it does not know to
  the enabled modules (`BezgelorWorld.ModuleCommands`).
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]

  alias Bezgelor.Module.Caller
  alias BezgelorDb.{Authorization, Repo}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorDb.Schema.{AdminAuditLog, InventoryItem}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Test.ModuleStub

  # A chest (handler/item_handlers_test.exs).
  @chest 447

  setup do
    saved = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)

    on_exit(fn ->
      if is_nil(saved),
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, saved)
    end)

    {account, character} = account_with_character()

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name,
        character: character
      }
    }

    {:ok, account: account, character: character, state: state}
  end

  defp line(text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    {:server_chat, PacketWriter.to_binary(writer)}
  end

  defp greet(fun), do: ModuleStub.install(command: [greet: fun])

  test "the words and the player reach the module, its lines the player", %{state: state} = ctx do
    test = self()

    greet(fn args, caller ->
      send(test, {:asked, args, caller})
      ["One.", "Two."]
    end)

    assert {packets, ^state} = ClientChatHandler.command("greet a b", state)
    assert packets == [line("One."), line("Two.")]

    assert_received {:asked, ["a", "b"], %Caller{} = caller}
    assert {caller.character_id, caller.name} == {ctx.character.id, ctx.character.name}
    assert {caller.account_id, caller.level} == {ctx.account.id, ctx.character.level}
    # Not in a zone here, and alone.
    assert {caller.in_world?, caller.group} == {false, []}
  end

  test "without the module the word is unknown", %{state: state} do
    assert {packets, _} = ClientChatHandler.command("greet", state)
    assert packets == [line("Unknown command: greet")]
  end

  test "a command of the server cannot be taken over", %{state: state} do
    ModuleStub.install(command: [where: fn _args, _caller -> ["Mine."] end])
    assert {packets, _} = ClientChatHandler.command("where", state)
    refute line("Mine.") in packets
    refute BezgelorWorld.ModuleCommands.command?("where")
  end

  test "the help line names the modules' commands", %{state: state} do
    greet(fn _args, _caller -> [] end)
    assert BezgelorWorld.ModuleCommands.help() == " | /c greet"
    {[{:server_chat, help} | _], _} = ClientChatHandler.command("help", state)
    Bezgelor.Hooks.put_table(%{})
    {[{:server_chat, plain} | _], _} = ClientChatHandler.command("help", state)
    assert byte_size(help) > byte_size(plain)
  end

  test "the worn items come with their quality and runes", %{state: state} = ctx do
    for {container, slot, runes} <- [
          {:equipped, 0, %{"slots" => [1, 2], "installed" => [30_000, 0]}},
          {:bag, 2, nil}
        ] do
      {:ok, _} =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: ctx.character.id,
          item_id: @chest,
          container_type: container,
          slot: slot,
          runes: runes
        })
        |> Repo.insert()
    end

    test = self()

    greet(fn _args, caller ->
      send(test, {:worn, Caller.worn(caller)})
      []
    end)

    ClientChatHandler.command("greet", state)
    assert_received {:worn, [worn]}
    assert %{item_id: @chest, slot: 0, runes: 1, quality: 4, family_id: 1} = worn
  end

  describe "a form that needs a permission" do
    setup do
      ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)

      greet(fn _args, caller ->
        if Caller.can?(caller, "characters.revive"), do: ["Yes."], else: ["No."]
      end)
    end

    defp logged(account) do
      Repo.all(
        from(a in AdminAuditLog,
          where: a.admin_account_id == ^account.id and a.action == "gm_command.greet",
          select: a.details
        )
      )
    end

    test "is refused to a player, and written down", %{state: state, account: account} do
      assert {packets, _} = ClientChatHandler.command("greet Someone", state)
      assert packets == [line("No.")]
      assert [%{"outcome" => "denied", "command" => "greet Someone"}] = logged(account)
    end

    test "is open to staff, and written down", %{state: state, account: account} do
      {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Admin"))
      assert {packets, _} = ClientChatHandler.command("greet Someone", state)
      assert packets == [line("Yes.")]

      assert [%{"outcome" => "ran", "permission" => "characters.revive"}] = logged(account)
    end
  end
end
