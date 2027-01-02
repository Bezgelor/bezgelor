defmodule BezgelorPortalWeb.SelfHostingDocsTest do
  use BezgelorPortalWeb.ConnCase, async: true
  @moduletag :no_client_data

  alias BezgelorPortalWeb.CommunityDocs

  # The "Run your own" pages (docs/community/self-hosting): running a server, and the admin
  # command reference, which must keep up with the chat handler's commands.

  @repo Path.expand("../../../../..", __DIR__)
  @chat_handler Path.join(
                  @repo,
                  "apps/bezgelor_world/lib/bezgelor_world/handler/client_chat_handler.ex"
                )
  @reference Path.join(@repo, "docs/community/self-hosting/admin-commands.md")
  @series ~w(self-hosting self-hosting-admin-commands)

  test "both pages render as a series in their own group, with menu entries", %{conn: conn} do
    for {slug, i} <- Enum.with_index(@series) do
      html = conn |> get("/community/docs/#{slug}") |> html_response(200)
      assert html =~ "doc-prose"
      assert html =~ ~s(href="/community/docs#run-your-own")

      pager = html |> String.split(~s(class="doc-pager")) |> Enum.at(1, "")
      other = Enum.at(@series, 1 - i)
      assert pager =~ ~s(href="/community/docs/#{other}")
      # two pages: no numbered parts, no contents box
      refute html =~ "Architecture walkthrough, part"
      refute html =~ ~s(<details class="doc-series">)
    end

    index = conn |> get("/community/docs") |> html_response(200)
    assert index =~ ~s(id="run-your-own")
    for slug <- @series, do: assert(index =~ ~s(href="/community/docs/#{slug}"))

    {"Run your own", links} = List.keyfind(CommunityDocs.nav(), "Run your own", 0)

    assert links == [
             {"Running a server", "/community/docs/self-hosting"},
             {"Admin commands", "/community/docs/self-hosting-admin-commands"}
           ]
  end

  test "the compose file keeps the database on the machine, as the guide says" do
    guide = File.read!(Path.join(@repo, "docs/community/self-hosting/README.md"))
    assert guide =~ "| 5433 | PostgreSQL | Nobody: keep it on the machine |"

    compose = File.read!(Path.join(@repo, "docker-compose.yml"))
    ports = Regex.scan(~r/^\s+- "(\S+:5432)"$/m, compose, capture: :all_but_first)
    assert ports == [["${POSTGRES_BIND:-127.0.0.1}:${POSTGRES_PORT:-5433}:5432"]]
  end

  test "the other series keep their subtitles right", %{conn: conn} do
    assert conn |> get("/community/docs/architecture-the-wire") |> html_response(200) =~
             "Architecture walkthrough, part 2 of 5"

    refute conn |> get("/community/docs/levelling-medic") |> html_response(200) =~
             "Architecture walkthrough, part"
  end

  test "the reference covers every command the chat handler dispatches", %{conn: _conn} do
    html = CommunityDocs.page("self-hosting-admin-commands").html
    source = File.read!(@chat_handler)

    [_, body] = String.split(source, "defp dispatch(parts, state) do", parts: 2)
    [dispatch | _] = String.split(body, ~s(["help" | _]), parts: 2)

    single =
      for [verb] <- Regex.scan(~r/^\s+\["(\w+)"/m, dispatch, capture: :all_but_first), do: verb

    grouped =
      for [list] <- Regex.scan(~r/category in \[([^\]]+)\]/, dispatch, capture: :all_but_first),
          [verb] <- Regex.scan(~r/"(\w+)"/, list, capture: :all_but_first),
          do: verb

    player = BezgelorWorld.PlayerCommands.verbs()
    verbs = Enum.uniq(single ++ grouped) -- player
    assert length(verbs) > 30

    for verb <- verbs do
      assert html =~ ~r{<code class="inline( game-command)?"[^>]*>/c #{verb}} or html =~ "/c #{verb} ",
             "the admin command reference does not mention /c #{verb}"
    end
  end

  test "it lists exactly the forms anyone may use", %{conn: _conn} do
    html = CommunityDocs.page("self-hosting-admin-commands").html

    for {category, args} <- [
          {"bank", []},
          {"bank", ["buyslot"]},
          {"durability", []},
          {"bindpoint", []}
        ] do
      assert BezgelorWorld.Services.Commands.public?(category, args)
      command = Enum.join(["/c", category | args], " ")
      assert html =~ ~r{<code class="inline game-command"[^>]*>#{Regex.escape(command)}</code>}
    end

    refute BezgelorWorld.Services.Commands.public?("recall", ["reset"])
    assert html =~ "characters.teleport"
    assert html =~ "gm_commands_for_all"
  end

  # A command table row: `/c ...` in the first cell, its permission in the second.
  defp documented_rows do
    for line <- @reference |> File.read!() |> String.split("\n"),
        String.starts_with?(line, "| `/c "),
        do:
          line
          |> String.trim_trailing("|")
          |> String.split(" | ")
          |> Enum.map(&String.trim(&1, "| "))
  end

  # The words of a documented form, with a stand-in for each <value> and the [optional] parts left out.
  defp form_words("`/c " <> rest) do
    rest
    |> String.trim_trailing("`")
    |> String.replace(~r/<[^>]*>/, "x")
    |> String.replace(~r/\[[^\]]*\]/, "")
    |> String.split()
  end

  test "every documented command shows its permission, the one the registry gives it" do
    rows = documented_rows()
    assert length(rows) > 150

    for [command, permission | _] <- rows do
      expected =
        case BezgelorWorld.CommandPermissions.required(form_words(command)) do
          :public -> "anyone"
          key when is_binary(key) -> "`#{key}`"
          other -> flunk("#{command} is documented, but the registry says #{inspect(other)}")
        end

      assert permission == expected,
             "#{command} is documented as needing #{permission}; BezgelorWorld.CommandPermissions says #{expected}"

      if expected != "anyone" do
        assert BezgelorDb.Authorization.Registry.declared?(String.trim(expected, "`"))
      end
    end

    # Every verb with an entry is documented (the player commands are in the player guide).
    documented = MapSet.new(rows, fn [command | _] -> hd(form_words(command)) end)
    player = BezgelorWorld.PlayerCommands.verbs() ++ ~w(help)

    for {verb, _, _} <- BezgelorWorld.CommandPermissions.commands(), verb not in player do
      assert MapSet.member?(documented, verb),
             "/c #{verb} has no row in the admin command reference"
    end
  end

  test "every verb and every form with a permission of its own has a row" do
    rows = Enum.map(documented_rows(), fn [command | _] -> form_words(command) end)

    documented =
      MapSet.new(rows, fn [verb | args] ->
        [BezgelorWorld.CommandPermissions.canonical(verb) | args]
      end)

    missing =
      for {verb, _default, forms} <- BezgelorWorld.CommandPermissions.commands(),
          words <- [[] | Enum.map(forms, &elem(&1, 0))],
          # `/c guess` and `/c wip` are aliases of `/c progress`, named in its row.
          verb not in ~w(guess wip),
          not Enum.any?(documented, &row_of?(&1, [verb | words])),
          do: "/c " <> Enum.join([verb | words] -- [:end], " ")

    assert missing == [], "the admin command reference has no row for: #{inspect(missing)}"

    page = File.read!(@reference)
    for alias_verb <- ~w(guess wip), do: assert(page =~ "`/c #{alias_verb}`")
  end

  # `:end` stands for the end of the line: only a row of exactly those words documents that form.
  defp row_of?(row, words) do
    case List.last(words) do
      :end -> row == Enum.drop(words, -1)
      _ -> List.starts_with?(row, words)
    end
  end

  test "the tester table lists exactly the forms the Tester role may run" do
    [_, section] =
      @reference |> File.read!() |> String.split("### Every command a Tester may run\n", parts: 2)

    [section | _] = String.split(section, "\n### ", parts: 2)

    listed =
      for line <- String.split(section, "\n"),
          String.starts_with?(line, "| "),
          [command] <- Regex.scan(~r{`/c ([^`]+)`}, line, capture: :all_but_first),
          [verb | args] = String.split(command),
          do: [BezgelorWorld.CommandPermissions.canonical(verb) | args]

    assert Enum.sort(listed) == Enum.sort(BezgelorWorld.CommandPermissions.tester_forms())
  end

  test "the roles section names the tiers and every built-in role", %{conn: _conn} do
    html = CommunityDocs.page("self-hosting-admin-commands").html
    assert html =~ ~s(id="roles-and-permissions")

    for tier <- BezgelorDb.Authorization.Registry.tiers(),
        do: assert(html =~ ~s(<code class="inline">#{tier}</code>), tier)

    for %{name: name} <- BezgelorDb.Authorization.Rules.builtin(),
        do: assert(html =~ "<strong>#{name}</strong>", name)
  end

  test "links go to the player guide and the repository; named files exist", %{conn: _conn} do
    running = CommunityDocs.page("self-hosting").html
    commands = CommunityDocs.page("self-hosting-admin-commands").html

    assert commands =~ ~s(href="/help/typing-commands")
    assert commands =~ ~s(href="/community/docs/self-hosting#development-or-a-release")

    assert running =~
             ~s(href="/community/docs/self-hosting-admin-commands#roles-and-permissions")

    assert running =~ "https://github.com/Bezgelor/bezgelor/blob/main/tools/extract/README.md"
    assert running =~ "https://github.com/Bezgelor/bezgelor/blob/main/docs/deploy/README.md"

    for html <- [running, commands],
        [path] <-
          Regex.scan(
            ~r/<code class="inline">((?:\.\/)?(?:apps|tools|scripts|config|deploy|docs)\/[^<\s]+?)<\/code>/,
            html,
            capture: :all_but_first
          ),
        path = String.trim_leading(path, "./") do
      assert File.exists?(Path.join(@repo, path)),
             "a self-hosting page names #{path}, which does not exist"
    end

    assert running =~ "BezgelorDb.Release.grant_role"

    assert Code.ensure_loaded?(BezgelorDb.Release) and
             function_exported?(BezgelorDb.Release, :grant_role, 2)
  end
end
