defmodule BezgelorPortal.FieldKitTest do
  @moduledoc """
  The Bezgelor Field Kit addon as shipped (addons/BezgelorFieldKit, docs/design/field-kit.md): the zip
  builds and holds exactly the addon's folder; the toc, the forms and the Lua agree with each other;
  nothing in it carries a Carbine notice; and the addon's logic passes its headless tests
  (addons/test/field_kit_test.lua; skipped where `lua5.1` or `luac5.1` is not installed). The download route serves the zip.
  """
  # Not async: the zip cache (`:persistent_term`) and the `:zip_built` telemetry event are global, and
  # the async page tests that render /download build the zip too, which races "built once and kept".
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :no_client_data

  alias BezgelorPortal.FieldKit

  @repo Path.expand("../../../..", __DIR__)
  @addon Path.join(@repo, "addons/BezgelorFieldKit")

  # Without Lua the test of the addon's own logic is counted as skipped, never as passed, and a line says so.
  @no_lua Enum.any?(~w(lua5.1 luac5.1), &(System.find_executable(&1) == nil)) &&
            "lua5.1 and luac5.1 are not installed: the Field Kit's Lua was not compiled or run"

  setup_all do
    if @no_lua, do: IO.puts("\n*** SKIPPED: #{@no_lua}. ***")
    :ok
  end

  defp file(name), do: File.read!(Path.join(@addon, name))

  test "the zip holds the addon's folder and nothing else" do
    assert FieldKit.available?()
    assert FieldKit.name() == "BezgelorFieldKit"
    assert FieldKit.version() =~ ~r/^\d+\.\d+\.\d+$/
    assert FieldKit.file_name() == "BezgelorFieldKit-#{FieldKit.version()}.zip"

    assert {:ok, zip} = FieldKit.zip()
    assert {:ok, entries} = :zip.unzip(zip, [:memory])
    names = entries |> Enum.map(fn {name, _} -> to_string(name) end) |> Enum.sort()

    on_disk =
      @addon
      |> Path.join("**")
      |> Path.wildcard()
      |> Enum.filter(&File.regular?/1)
      |> Enum.map(&("BezgelorFieldKit/" <> Path.relative_to(&1, @addon)))
      |> Enum.sort()

    assert names == on_disk
    assert "BezgelorFieldKit/toc.xml" in names
    assert Enum.all?(names, &String.starts_with?(&1, "BezgelorFieldKit/"))

    {_, toc} =
      Enum.find(entries, fn {name, _} -> to_string(name) == "BezgelorFieldKit/toc.xml" end)

    assert toc == file("toc.xml")
  end

  test "the toc names the addon as its folder, by Bezgelor, at the client's API version, and every file it lists exists" do
    toc = file("toc.xml")
    assert {:ok, _} = xml(toc)
    assert toc =~ ~s(Name="BezgelorFieldKit")
    assert toc =~ ~s(Author="Bezgelor")
    # Apollo.GetAPIVersion() in the client returns 16 (docs/research/2026-10-22-addon-channel.md).
    assert toc =~ ~s(APIVersion="16")

    # The client loads an addon it has no setting for unless its toc says NoDefaultLoad="1", and the
    # Addons page is only open in the world, so the install steps have nothing to tick
    # (docs/research/2026-10-22-addon-channel.md).
    refute toc =~ "NoDefaultLoad"

    listed =
      for [_, kind, name] <- Regex.scan(~r/<(Script|Form|SpriteXMLFile) Name="([^"]+)"/, toc),
          do: {kind, name}

    assert length(listed) >= 2

    for {_kind, name} <- listed,
        do: assert(File.exists?(Path.join(@addon, name)), "#{name} is listed but missing")

    # Besides the toc's files: the textures the sprite file names.
    shipped = @addon |> File.ls!() |> Enum.reject(&(&1 == "toc.xml")) |> Enum.sort()

    assert shipped == Enum.sort(Enum.uniq(Enum.map(listed, &elem(&1, 1)) ++ textures())),
           "a file in the folder is not in the toc or the sprite file"
  end

  # The textures the sprite file names, as files of this folder.
  defp textures do
    for [_, t] <- Regex.scan(~r/Texture="([^"]+)"/, file("FieldKitSprites.xml")), uniq: true do
      String.replace_prefix(t, "BezgelorFieldKit\\", "")
    end
  end

  # The checks on the add-on's own sprite (docs/design/field-kit.md, "The title logo"): each a
  # reason the logo could fail to show that can be told without the client.
  describe "the title logo" do
    test "the sprite file is declared in the toc and loaded by the same name, and both ship" do
      toc = file("toc.xml")
      assert [_, sheet] = Regex.run(~r/<SpriteXMLFile Name="([^"]+)"\/>/, toc)
      assert [_, ^sheet] = Regex.run(~r/Apollo\.LoadSprites, "([^"]+)"/, file("FieldKit.lua"))
      # Exact case: the name as the folder lists it.
      assert sheet in File.ls!(@addon)

      {:ok, zip} = FieldKit.zip()
      {:ok, entries} = :zip.unzip(zip, [:memory])
      names = Enum.map(entries, fn {name, _} -> to_string(name) end)
      assert "BezgelorFieldKit/#{sheet}" in names

      for t <- textures(),
          do: assert("BezgelorFieldKit/#{t}" in names, "#{t} is not in the zip")
    end

    test "every texture is named from the Addons folder, as <folder>\\<file>, and that file ships" do
      sheet = file("FieldKitSprites.xml")
      assert {:ok, _} = xml(sheet)

      # The client resolves a path that has no UI\, ui\ or Map\ prefix and no ":" against the
      # Addons folder (0x1400fe2e0); the add-on's folder is the toc's Name.
      for [_, t] <- Regex.scan(~r/Texture="([^"]+)"/, sheet) do
        assert [_, folder, name] = Regex.run(~r/^([^\\:]+)\\([^\\:]+)$/, t)
        assert folder == FieldKit.name()
        assert name in File.ls!(@addon), "#{t}: no #{name} in the folder (case matters)"
      end
    end

    test "every sprite of ours that the form or the Lua names is defined, and the form's others are stock" do
      sheet = file("FieldKitSprites.xml")
      forms = file("FieldKit.xml")
      defined = MapSet.new(Regex.scan(~r/<Sprite Name="([^"]+)"/, sheet), fn [_, n] -> n end)

      used =
        Regex.scan(~r/"(BezgelorFieldKit_\w+)"/, forms <> file("FieldKit.lua"))
        |> Enum.map(fn [_, n] -> n end)

      assert "BezgelorFieldKit_Logo" in used

      for name <- used,
          do: assert(MapSet.member?(defined, name), "#{name} is not in FieldKitSprites.xml")

      # Every other sprite the form names is a stock one, "Doc:Name".
      for [_, name] <- Regex.scan(~r/\s(?:Sprite|Base)="([^"]+)"/, forms),
          not MapSet.member?(defined, name),
          do: assert(name =~ ":", "#{name} is neither ours nor a stock Doc:Name")
    end

    test "the texture is an uncompressed 32-bit TGA with alpha, a power of two, holding each frame" do
      [t] = textures()
      data = File.read!(Path.join(@addon, t))

      <<0, 0, 2, _::binary-size(9), w::little-16, h::little-16, 32, descriptor, _::binary>> =
        data

      assert Bitwise.band(descriptor, 0x0F) == 8, "8 alpha bits"
      assert Bitwise.band(w, w - 1) == 0 and Bitwise.band(h, h - 1) == 0, "#{w} x #{h}"
      assert byte_size(data) == 18 + w * h * 4

      for [frame] <- Regex.scan(~r/<Frame [^>]*\/>/, file("FieldKitSprites.xml")) do
        attrs = Map.new(Regex.scan(~r/(\w+)="([^"]*)"/, frame), fn [_, k, v] -> {k, v} end)
        assert String.to_integer(attrs["x5"]) <= w and String.to_integer(attrs["y5"]) <= h
        assert attrs["Stretchy"] == "1"
      end
    end

    test "the logo is a window of the title that lets the mouse through; the words stay as its fallback" do
      forms = file("FieldKit.xml")
      assert [logo] = Regex.run(~r/<Control [^>]*Name="Logo"[^>]*>/, forms)
      assert logo =~ ~s(Sprite="BezgelorFieldKit_Logo")
      assert logo =~ ~s(Picture="1")
      assert logo =~ ~s(IgnoreMouse="1")
      refute logo =~ "NoClip"
      refute forms =~ ~s(Name="Badge")
      assert forms =~ ~s(Name="Title")
    end
  end

  test "every tooltip shows at the cursor, not at the NavText anchor over the chat window" do
    # A window's tooltip type is NavText unless its form says otherwise, and the stock ToolTips
    # add-on puts the NavText anchor above the chat window (docs/design/field-kit.md, "Tooltips").
    forms = file("FieldKit.xml")

    for [tag] <- Regex.scan(~r/<(?:Control|Form) [^>]*\sTooltip="[^"]*"[^>]*>/, forms) do
      name = with [_, n] <- Regex.run(~r/\sName="([^"]+)"/, tag), do: n

      assert tag =~ ~s(TooltipType="OnCursor"),
             "#{inspect(name)} has a tooltip without TooltipType=\"OnCursor\""
    end

    lua =
      Enum.map_join(
        ~w(FieldKit.lua Tester.lua Wizard.lua Quests.lua Retest.lua Tracker.lua),
        "\n",
        &file/1
      )

    # Windows the Lua gives a tooltip: `local wndX = ...FindChild("Name")` then `wndX:SetTooltip`.
    from_lua =
      for [_, var, name] <- Regex.scan(~r/local (\w+) = [^\n]*FindChild\("(\w+)"\)\s*\n/, lua),
          lua =~ "#{var}:SetTooltip(",
          uniq: true,
          do: name

    assert "StatusText" in from_lua
    assert "TabTester" in from_lua

    for name <- from_lua do
      assert [tag] = Regex.run(~r/<Control [^>]*Name="#{name}"[^>]*>/, forms)

      assert tag =~ ~s(TooltipType="OnCursor"),
             "#{name} gets a tooltip from the Lua but has no TooltipType"
    end
  end

  test "the forms are well-formed, and the Lua and the forms agree on names" do
    forms = file("FieldKit.xml")
    assert {:ok, _} = xml(forms)

    lua =
      Enum.map_join(
        ~w(Config.lua Errors.lua Json.lua Link.lua Tester.lua Wizard.lua Quests.lua Retest.lua Testing.lua News.lua Settings.lua Tracker.lua FieldKit.lua),
        "\n",
        &file/1
      )

    names = MapSet.new(Regex.scan(~r/\sName="([^"]+)"/, forms), fn [_, n] -> n end)

    for [_, name] <- Regex.scan(~r/FindChild\("([^"]+)"\)/, lua) do
      assert MapSet.member?(names, name),
             "FindChild(#{inspect(name)}) has no control of that name in FieldKit.xml"
    end

    for [_, name] <- Regex.scan(~r/LoadForm\(self\.xmlDoc, "([^"]+)"/, lua) do
      assert forms =~ ~s(<Form Class=) and forms =~ ~s(Name="#{name}"),
             "LoadForm(#{inspect(name)}) is not a form"
    end

    methods = MapSet.new(Regex.scan(~r/function FieldKit:(\w+)\(/, lua), fn [_, m] -> m end)

    for [_, function] <- Regex.scan(~r/<Event Name="\w+" Function="(\w+)"\/>/, forms) do
      assert MapSet.member?(methods, function),
             "the event handler #{function} is not a method of the addon"
    end

    for [_, handler] <-
          Regex.scan(~r/Register(?:EventHandler|SlashCommand)\("?[^"]*"?,\s*"(\w+)"/, lua) do
      assert MapSet.member?(methods, handler), "#{handler} is registered but not defined"
    end

    # Errors.lua runs every On... method of the addon guarded, so each function the client calls
    # by name (window events, events, slash commands, timers, the XML document, the link's channel
    # and timer) must be one of them.
    called =
      Regex.scan(~r/<Event Name="\w+" Function="(\w+)"\/>/, forms) ++
        Regex.scan(~r/Register(?:EventHandler|SlashCommand)\("?[^"]*"?,\s*"(\w+)"/, lua) ++
        Regex.scan(~r/ApolloTimer\.Create\([^,]+,\s*\w+,\s*"(\w+)",\s*self\)/, lua) ++
        Regex.scan(~r/RegisterCallback\("(\w+)"/, lua) ++
        Regex.scan(~r/self:Handler\("(\w+)"/, lua)

    assert length(called) > 40

    for [_, name] <- called do
      assert name =~ ~r/^On/ and MapSet.member?(methods, name),
             "#{name} is called by the client but is not a guarded On... method of the addon"
    end
  end

  test "the addon is ours: no Carbine notice, and its author is Bezgelor" do
    for {path, contents} <- FieldKit.files() do
      refute contents =~ ~r/Copyright.*Carbine|NCSOFT Corporation/i,
             "#{path} carries a Carbine notice"
    end
  end

  test "the channel name is the server's" do
    assert file("Config.lua") =~ ~s(ChannelName = "#{BezgelorWorld.FieldKit.channel_name()}")
  end

  @tag :lua
  @tag skip: @no_lua
  test "each Lua file compiles, and the addon's headless tests pass (lua5.1)" do
    for name <-
          ~w(Config.lua Errors.lua Json.lua Link.lua Tester.lua Wizard.lua Quests.lua Retest.lua Testing.lua News.lua Settings.lua Tracker.lua FieldKit.lua) do
      assert {_, 0} =
               System.cmd("luac5.1", ["-p", Path.join(@addon, name)], stderr_to_stdout: true)
    end

    {out, status} =
      System.cmd("lua5.1", [Path.join(@repo, "addons/test/field_kit_test.lua"), @addon],
        stderr_to_stdout: true,
        cd: @repo
      )

    assert status == 0, out
    assert out =~ ~r/\d+ checks passed, 0 failed/
  end

  test "/downloads/field-kit.zip serves the zip; /download and the guide link to it", %{
    conn: conn
  } do
    conn = get(conn, "/downloads/field-kit.zip")
    assert conn.status == 200
    assert get_resp_header(conn, "content-type") |> hd() =~ "application/zip"

    assert get_resp_header(conn, "content-disposition") |> hd() =~
             "BezgelorFieldKit-#{FieldKit.version()}.zip"

    assert {:ok, [_ | _]} = :zip.unzip(conn.resp_body, [:memory])

    download = build_conn() |> get("/download") |> html_response(200)
    assert download =~ ~s(href="/downloads/field-kit.zip")
    assert download =~ ~s(href="/help/field-kit")

    guide = build_conn() |> get("/help/field-kit") |> html_response(200)
    assert guide =~ "/downloads/field-kit.zip"
    assert guide =~ "/c quest setup"
    assert guide =~ "%APPDATA%"

    # The stock options screen enables Addons only in the world: neither page sends players to it
    # before login, and both say why it is greyed out there.
    for page <- [download, guide] do
      refute page =~ ~r/character select[^.]*Addons/i
      assert page =~ "greyed out"
    end
  end

  test "the zip is built once and kept: the same bytes, its SHA-256 on the download and the page",
       %{conn: conn} do
    FieldKit.clear_cache()
    me = self()
    handler = "field-kit-zip-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:bezgelor, :field_kit, :zip_built],
      fn _event, _measurements, _meta, _ -> send(me, :zip_built) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    first = get(conn, "/downloads/field-kit.zip")
    second = get(build_conn(), "/downloads/field-kit.zip")
    assert first.status == 200 and second.status == 200

    # Built for the first request only.
    assert_received :zip_built
    refute_received :zip_built
    assert first.resp_body == second.resp_body

    digest = :crypto.hash(:sha256, first.resp_body)
    hex = Base.encode16(digest, case: :lower)
    assert FieldKit.sha256() == {:ok, hex}
    assert get_resp_header(first, "x-checksum-sha256") == [hex]
    assert get_resp_header(first, "repr-digest") == ["sha-256=:#{Base.encode64(digest)}:"]

    download = build_conn() |> get("/download") |> html_response(200)
    assert download =~ hex

    # Built again (a restart, another node), it is the same bytes.
    FieldKit.clear_cache()
    assert FieldKit.zip() == {:ok, first.resp_body}
  end

  defp xml(text) do
    {doc, _} = text |> String.to_charlist() |> :xmerl_scan.string(quiet: true)
    {:ok, doc}
  catch
    :exit, reason -> {:error, reason}
  end
end
