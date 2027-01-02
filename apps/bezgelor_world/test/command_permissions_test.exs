defmodule BezgelorWorld.CommandPermissionsTest do
  @moduledoc """
  Each chat command form needs its own permission (docs/design/roles-and-permissions.md): the
  registry covers every verb the handler dispatches, each built-in role gets the commands its rule
  says, the public forms stay open, and a privileged command is written to the audit log.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{Accounts, Authorization}
  alias BezgelorDb.Authorization.{Registry, Sync}
  alias BezgelorWorld.CommandPermissions
  alias BezgelorWorld.Handler.ClientChatHandler

  @handler Path.expand("../lib/bezgelor_world/handler/client_chat_handler.ex", __DIR__)

  setup do
    saved = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)

    on_exit(fn ->
      if is_nil(saved),
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, saved)
    end)

    :ok
  end

  # The verbs the handler's dispatch matches, read from its source.
  defp dispatched_verbs do
    source = File.read!(@handler)
    [_, body] = String.split(source, "defp dispatch(parts, state) do", parts: 2)
    [dispatch | _] = String.split(body, ~s(["help" | _]), parts: 2)

    single =
      for [verb] <- Regex.scan(~r/^\s+\["(\w+)"/m, dispatch, capture: :all_but_first), do: verb

    grouped =
      for [list] <- Regex.scan(~r/category in \[([^\]]+)\]/, dispatch, capture: :all_but_first),
          [verb] <- Regex.scan(~r/"(\w+)"/, list, capture: :all_but_first),
          do: verb

    Enum.uniq(single ++ grouped ++ ["help"])
  end

  describe "the registry" do
    test "every dispatched verb has an entry, and every entry is dispatched" do
      verbs = dispatched_verbs()
      assert length(verbs) > 40

      for verb <- verbs do
        assert verb in CommandPermissions.verbs(),
               "/c #{verb} has no entry in BezgelorWorld.CommandPermissions"
      end

      for {verb, _default, _forms} <- CommandPermissions.commands() do
        assert verb in verbs,
               "BezgelorWorld.CommandPermissions lists /c #{verb}, which the handler does not dispatch"
      end
    end

    test "every key a command names is declared" do
      for key <- CommandPermissions.keys(), do: assert(Registry.declared?(key), key)
    end

    test "forms: the longest match wins, :end is the end of the line, the default covers the rest" do
      assert CommandPermissions.required(~w(tp next)) == "characters.teleport"

      assert CommandPermissions.required(~w(character effectivelevel 9)) ==
               "characters.modify_level"

      assert CommandPermissions.required(~w(character stat 11 9)) == "characters.modify_level"
      assert CommandPermissions.required(~w(teleport coordinates 1 2 3)) == "characters.teleport"
      assert CommandPermissions.required(~w(loot pinatas)) == "loot.view"
      assert CommandPermissions.required(~w(loot pinatas on)) == "loot.manage"
      assert CommandPermissions.required(~w(loot pinata 10)) == "loot.pinata"
      assert CommandPermissions.required(~w(death)) == "characters.view"
      assert CommandPermissions.required(~w(death revive)) == "characters.revive"
      assert CommandPermissions.required(~w(death god)) == "world.death_rules"
      assert CommandPermissions.required(~w(death god off)) == "world.death_rules"
      assert CommandPermissions.required(~w(death mode retail)) == "world.death_rules"
      assert CommandPermissions.required(~w(death whatever)) == "world.death_rules"
      assert CommandPermissions.required(~w(item add 5)) == "characters.modify_items"
      assert CommandPermissions.required(~w(item fill)) == "characters.modify_items"
      assert CommandPermissions.required(~w(item fill 2)) == "characters.modify_items"
      assert CommandPermissions.required(~w(item clear-filler)) == "characters.modify_items"
      assert CommandPermissions.required(~w(account item list)) == "users.view"
      assert CommandPermissions.required(~w(account item add 5)) == "economy.grant_items"
      assert CommandPermissions.required(~w(store mode)) == "store.view"
      assert CommandPermissions.required(~w(store mode free)) == "store.manage"
      assert CommandPermissions.required(~w(latency)) == "server.view_metrics"
      assert CommandPermissions.required(~w(bots status)) == "bots.manage"
      assert CommandPermissions.required(~w(bots off)) == "bots.manage"
      assert CommandPermissions.required(~w(nosuchverb)) == :unknown
    end

    test "the public forms are exactly the player commands and the service forms that are public" do
      for verb <- BezgelorWorld.PlayerCommands.verbs() ++ ["help"] do
        assert CommandPermissions.required([verb]) == :public, verb
      end

      for {category, args} <- [
            {"bank", []},
            {"bank", ["buyslot"]},
            {"durability", []},
            {"bindpoint", []}
          ] do
        assert BezgelorWorld.Services.Commands.public?(category, args)
        assert CommandPermissions.required([category | args]) == :public
      end

      for {category, args} <- [
            {"bank", ["slots", "2"]},
            {"durability", ["repair"]},
            {"bindpoint", ["clear"]},
            {"recall", ["reset"]}
          ] do
        refute BezgelorWorld.Services.Commands.public?(category, args)
        assert is_binary(CommandPermissions.required([category | args]))
      end
    end
  end

  describe "each role, per command" do
    setup do
      ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)

      accounts =
        for role <- [
              "Player",
              "Tester",
              "Moderator",
              "Game Master",
              "Senior GM",
              "Admin",
              "Super Admin"
            ],
            into: %{} do
          {:ok, account} =
            Accounts.create_account(
              "perm#{System.unique_integer([:positive])}@test.local",
              "password"
            )

          # create_account gives every account the Player role
          if role != "Player",
            do:
              {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role))

          {role, account}
        end

      {:ok, accounts: accounts}
    end

    defp may?(account, line) do
      state = %{session_data: %{account_id: account.id}}

      case ClientChatHandler.access(String.split(line), state) do
        :public -> true
        {:granted, _} -> true
        {:denied, _} -> false
      end
    end

    test "a Moderator can mute but not teleport", %{accounts: a} do
      assert Authorization.has_permission?(a["Moderator"], "chat.mute")
      refute may?(a["Moderator"], "tp next")
      assert may?(a["Moderator"], "quest list")
      refute may?(a["Moderator"], "character level 10")
    end

    test "a Game Master can teleport and set a level but not grant currency", %{accounts: a} do
      gm = a["Game Master"]
      # The target kill stays a world power for staff; only the Tester role's form opens it.
      refute may?(gm, "loot pinata kill")
      assert may?(gm, "tp next")
      assert may?(gm, "teleport location 100")
      assert may?(gm, "character level 10")
      assert may?(gm, "quest prep 5960")
      assert may?(gm, "death revive")
      refute may?(gm, "currency character add credits 100")
      refute may?(gm, "currency account add omnibits 100")
      refute may?(gm, "item add 1")
      refute may?(gm, "item fill")
      refute may?(gm, "item fill 2")
      refute may?(gm, "item clear-filler")
      refute may?(gm, "event start 1")
      refute may?(gm, "bots off")
    end

    test "a Senior GM can grant currency and change the world, not the server's settings", %{
      accounts: a
    } do
      sgm = a["Senior GM"]
      assert may?(sgm, "currency character add credits 100")
      assert may?(sgm, "item add 1")
      assert may?(sgm, "item fill")
      assert may?(sgm, "item fill 2")
      assert may?(sgm, "item clear-filler")
      assert may?(sgm, "event start 1")
      assert may?(sgm, "death mode retail")
      # /c latency shows every connection's round trips: a server metric, so read tier.
      assert may?(sgm, "latency")
      refute may?(sgm, "events debug global on")
      refute may?(sgm, "script reload")
    end

    test "Admin and Super Admin can use every command", %{accounts: a} do
      for role <- ["Admin", "Super Admin"],
          {verb, _, forms} <- CommandPermissions.commands(),
          words <- [
            [verb] | Enum.map(forms, fn {w, _} -> [verb | Enum.reject(w, &(&1 == :end))] end)
          ] do
        assert may?(a[role], Enum.join(words ++ ["x"], " ")),
               "#{role}: /c #{Enum.join(words, " ")}"
      end
    end

    test "a Player can do none of them; the public forms work for all", %{accounts: a} do
      for line <- [
            "tp next",
            "character level 10",
            "currency character add credits 1",
            "quest list",
            "events status",
            "latency",
            "bots status"
          ] do
        refute may?(a["Player"], line), line
      end

      for {_role, account} <- a,
          line <- [
            "bank",
            "bank buyslot",
            "durability",
            "bindpoint",
            "stuck",
            "where",
            "why",
            "bug",
            "help"
          ] do
        assert may?(account, line), line
      end
    end

    test "a Tester runs exactly the tester forms, on its own character", %{accounts: a} do
      tester = a["Tester"]

      for line <- [
            "quest info 5960",
            "quest list",
            "quest add 5960",
            "quest prep 5960",
            "quest complete 5960",
            "quest finish 5960",
            "quest reset 5960",
            "quest setup 5960 reset level prep go",
            "tp quest 5960",
            "teleport next",
            "tp npc 1234",
            "teleport coordinates 1 2 3 4",
            "teleport location 100",
            "character level 10",
            "character xp 500",
            "death revive",
            "death kill",
            "loot pinata kill",
            "item add 1",
            "item fill",
            "item fill 2",
            "item clear-filler"
          ] do
        assert may?(tester, line), line

        assert {:granted, "tester.tools"} =
                 ClientChatHandler.access(String.split(line), %{
                   session_data: %{account_id: tester.id}
                 }),
               line
      end

      for line <- [
            "teleport transmat",
            "character resource 1 100",
            "death mode retail",
            "death cooldown",
            "currency character add credits 100",
            "event start 1",
            "loot pinatas on",
            "house visit Someone",
            "account currency list",
            "achievement list"
          ] do
        refute may?(tester, line), line
      end

      # Every form the Field Kit's tester ops stand for is a tester form.
      for form <- CommandPermissions.tester_forms() do
        assert CommandPermissions.tester_form?(form), inspect(form)
      end
    end

    test "on the testing realm every account is a tester; on production nobody", %{accounts: a} do
      previous = Application.get_env(:bezgelor_world, :instance)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :instance, previous),
          else: Application.delete_env(:bezgelor_world, :instance)
      end)

      Application.put_env(:bezgelor_world, :instance, name: "production", default_roles: "")
      refute may?(a["Player"], "quest setup 5960")
      refute may?(a["Player"], "teleport coordinates 1 2 3 4")
      refute may?(a["Player"], "item add 1")
      refute may?(a["Player"], "item fill")

      Application.put_env(:bezgelor_world, :instance, name: "testing", default_roles: "Tester")
      assert may?(a["Player"], "quest setup 5960")
      assert may?(a["Player"], "tp quest 5960")
      assert may?(a["Player"], "teleport coordinates 1 2 3 4")
      refute may?(a["Player"], "event start 1")
      assert may?(a["Player"], "item add 1")
      assert may?(a["Player"], "item fill")
      assert may?(a["Player"], "item clear-filler")
    end

    test "the development switch lets everything through", %{accounts: a} do
      Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
      state = %{session_data: %{account_id: a["Player"].id}}

      assert {:switch, "economy.grant_currency"} =
               ClientChatHandler.access(~w(currency account add omnibits 1), state)
    end
  end

  describe "the audit log" do
    setup do
      ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
      :ok
    end

    test "a privileged command writes who, the target, the command and the outcome" do
      {:ok, account} =
        Accounts.create_account(
          "audit#{System.unique_integer([:positive])}@test.local",
          "password"
        )

      {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Game Master"))

      state = %{
        session_data: %{account_id: account.id, character_id: 4242, character_name: "Auditor"}
      }

      {_packets, _state} = ClientChatHandler.command("events status", state)

      assert [entry] = Authorization.list_audit_log(admin_id: account.id)
      assert entry.action == "gm_command.events"
      assert entry.target_type == "character" and entry.target_id == 4242

      assert %{
               "command" => "events status",
               "args" => ["status"],
               "permission" => "stream.view",
               "outcome" => "ran",
               "character" => "Auditor"
             } = entry.details

      # Refused: Game Masters may not grant currency.
      {packets, _state} = ClientChatHandler.command("currency character add credits 100", state)
      assert length(packets) == 1

      entries = Authorization.list_audit_log(admin_id: account.id)
      assert length(entries) == 2
      denied = Enum.find(entries, &(&1.action == "gm_command.currency"))
      assert %{"outcome" => "denied", "permission" => "economy.grant_currency"} = denied.details
    end

    test "repeated refusals of one verb collapse to one row a minute, typed or from the Field Kit" do
      {:ok, account} =
        Accounts.create_account(
          "audit#{System.unique_integer([:positive])}@test.local",
          "password"
        )

      state = %{
        session_data: %{account_id: account.id, character_id: 4243, character_name: "Pest"}
      }

      # An ordinary player asks for a teleport 40 times, typed and through the Field Kit.
      for n <- 1..20 do
        ClientChatHandler.command("tp npc #{n}", state)

        BezgelorWorld.FieldKit.Requests.handle(
          %{v: 1, id: n, op: "tp.npc", args: %{"creature_id" => n}},
          state
        )
      end

      # And once for another verb: the first refusal of each verb is kept.
      ClientChatHandler.command("currency character add credits 100", state)

      entries = Authorization.list_audit_log(admin_id: account.id)
      assert length(entries) == 2
      teleport = Enum.find(entries, &(&1.action == "gm_command.teleport"))
      # The first refusal as it was typed; the count, and the last one (the Field Kit's).
      assert %{"outcome" => "denied", "command" => "tp npc 1", "count" => 40} = teleport.details
      assert teleport.details["last_command"] == "teleport npc 20"
      currency = Enum.find(entries, &(&1.action == "gm_command.currency"))
      assert %{"outcome" => "denied"} = currency.details
      refute Map.has_key?(currency.details, "count")

      # A minute after the last row, the next refusal is a row of its own.
      BezgelorDb.Repo.update_all(
        from(l in BezgelorDb.Schema.AdminAuditLog, where: l.id == ^teleport.id),
        set: [inserted_at: DateTime.utc_now() |> DateTime.add(-61) |> DateTime.truncate(:second)]
      )

      ClientChatHandler.command("tp npc 99", state)
      assert length(Authorization.list_audit_log(admin_id: account.id)) == 3

      # A command that ran is never collapsed.
      {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Game Master"))
      ClientChatHandler.command("events status", state)
      ClientChatHandler.command("events status", state)

      ran =
        Authorization.list_audit_log(admin_id: account.id)
        |> Enum.filter(&(&1.details["outcome"] == "ran"))

      assert length(ran) == 2
    end

    test "public commands are not audited" do
      {:ok, account} =
        Accounts.create_account(
          "audit#{System.unique_integer([:positive])}@test.local",
          "password"
        )

      ClientChatHandler.command("help", %{session_data: %{account_id: account.id}})
      assert Authorization.list_audit_log(admin_id: account.id) == []
    end
  end
end
