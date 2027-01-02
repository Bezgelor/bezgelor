defmodule BezgelorPortalWeb.ClientCrashReportsTest do
  @moduledoc """
  The crash reports the game client sends (`POST /errors.php`, #2072): their files under the server's data folder
  (`BezgelorPortal.ClientFiles`, `$XDG_DATA_HOME/bezgelor`) and the bug report each crash files, by the client's
  system identity. Changes the environment, so not async.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import Ecto.Query

  alias BezgelorDb.{BugReports, Repo}
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.ClientFiles
  alias BezgelorPortalWeb.Plugs.CrashReport

  setup tags do
    :ok = BezgelorDb.DataCase.checkout_sandbox(tags)

    # Every test's uploads come from this address.
    for limit <- ~w(crash_new crash_room), do: Hammer.delete_buckets("#{limit}:127.0.0.1")

    home = Path.join(System.tmp_dir!(), "client-files-#{System.unique_integer([:positive])}")
    File.mkdir_p!(home)
    previous = System.get_env("XDG_DATA_HOME")
    System.put_env("XDG_DATA_HOME", home)

    on_exit(fn ->
      if previous, do: System.put_env("XDG_DATA_HOME", previous), else: System.delete_env("XDG_DATA_HOME")
      File.rm_rf!(home)
    end)

    :ok
  end

  defp mode(path), do: Bitwise.band(File.stat!(path).mode, 0o777)

  @id "Program=WildStar64\r\nBuild=16042\r\nType=FatalError\r\nAddress=0x1400\r\nHash=AB12cd/../34\r\nMachine=X\r\n"

  defp crash_reports, do: Repo.all(from(r in BugReport, where: r.source == "client_crash", order_by: r.id))

  test "a report is kept by its hash, with its four parts, and answered 200", %{conn: conn} do
    conn =
      post(conn, "/errors.php", %{
        "Id" => @id,
        "Info" => "stack",
        "Dump" => "MDMP",
        "Log" => "log lines"
      })

    assert conn.status == 200
    assert conn.halted

    [report] = Path.wildcard(Path.join([ClientFiles.crash_reports_dir(), "AB12cd34", "*"]))
    assert File.read!(Path.join(report, "id.txt")) == @id
    assert File.read!(Path.join(report, "info.txt")) == "stack"
    assert File.read!(Path.join(report, "dump.dmp")) == "MDMP"
    assert File.read!(Path.join(report, "log.txt")) == "log lines"
  end

  test "only the server's own account can open a report, also in a folder that was open before", %{conn: conn} do
    root = ClientFiles.crash_reports_dir()
    hash = Path.join(root, "AB12cd34")
    File.mkdir_p!(hash)
    for dir <- [root, hash], do: File.chmod!(dir, 0o777)

    params = %{"Id" => @id, "Info" => "stack", "Dump" => "MDMP", "Log" => "log lines"}
    assert post(conn, "/errors.php", params).status == 200

    [report] = Path.wildcard(Path.join(hash, "*"))
    assert for(dir <- [root, hash, report], do: mode(dir)) == [0o700, 0o700, 0o700]
    files = File.ls!(report)
    assert length(files) == 4
    for file <- files, do: assert({file, mode(Path.join(report, file))} == {file, 0o600})
  end

  # The umask belongs to the whole process, so the report is written by a second one with none.
  test "the modes do not depend on the umask" do
    home = Path.dirname(Path.dirname(ClientFiles.crash_reports_dir()))
    paths = Enum.flat_map(:code.get_path(), &[~c"-pa", &1])

    {:ok, peer, _node} =
      :peer.start_link(%{
        connection: :standard_io,
        exec: {~c"/bin/sh", [~c"-c", ~c"umask 000; exec erl \"$@\"", ~c"sh"]},
        args: paths
      })

    plain = Path.join(home, "plain")
    :ok = :peer.call(peer, File, :write, [plain, ""])
    assert mode(plain) == 0o666

    root = Path.join(home, "loose/crash-reports")
    files = [{"id.txt", "id"}, {"dump.dmp", "MDMP"}]
    assert :peer.call(peer, ClientFiles, :keep_crash_report, [root, "AB/1", files]) == :ok
    :peer.stop(peer)

    assert File.read!(Path.join(root, "AB/1/dump.dmp")) == "MDMP"
    for dir <- ["", "AB", "AB/1"], do: assert(mode(Path.join(root, dir)) == 0o700)
    for file <- ["AB/1/id.txt", "AB/1/dump.dmp"], do: assert(mode(Path.join(root, file)) == 0o600)
  end

  test "a report whose files cannot be made private is not kept, and its content is not logged" do
    params = %{"Id" => @id, "Info" => "stack of somebody", "Dump" => "MDMP"}
    root = ClientFiles.crash_reports_dir()

    # The first mode set (the folder), a later one (a file), and one that is accepted without effect.
    no_folder = fn _path, _mode -> {:error, :eperm} end
    no_file = fn path, mode -> if mode == 0o600, do: {:error, :eperm}, else: File.chmod(path, mode) end
    no_effect = fn path, mode -> if mode == 0o600, do: File.chmod(path, 0o644), else: File.chmod(path, mode) end

    for {chmod, reason} <- [{no_folder, :eperm}, {no_file, :eperm}, {no_effect, :mode_not_set}] do
      logged =
        ExUnit.CaptureLog.capture_log(fn ->
          assert CrashReport.store(params, chmod: chmod) == {:error, reason}
        end)

      assert logged =~ "[CrashReport] not kept"
      refute logged =~ ~r/somebody|Machine|AB12/
      assert Path.wildcard(Path.join(root, "**/*.{txt,dmp}")) == []
      assert crash_reports() == []
    end
  end

  # The client writes its whole command line into Info, as `  <exe> /auth <host> ...`, an argument with a space in
  # quotes.
  test "a password or sign-in token on the client's command line is not stored anywhere", %{conn: conn} do
    line = ~S(  C:\Games\WildStar64.exe /auth play.example /Password "two secret words" -authtoken=T0KEN-secret /lang en)
    info = "// Exception\r\n#{line}\r\n  somebody@SOMEPC\r\n"
    log = "start: /PASSWORD hunter2secret /lang en\r\nlog lines\r\n"
    id = String.replace(@id, "Type=FatalError", "Type=FatalError /password idsecret")

    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    logged =
      ExUnit.CaptureLog.capture_log([level: :info], fn ->
        assert post(conn, "/errors.php", %{"Id" => id, "Info" => info, "Log" => log}).status ==
                 200
      end)

    assert logged =~ "[CrashReport] kept"
    [dir] = Path.wildcard(Path.join([ClientFiles.crash_reports_dir(), "AB12cd34", "*"]))

    assert File.read!(Path.join(dir, "info.txt")) ==
             "// Exception\r\n" <>
               ~S(  C:\Games\WildStar64.exe /auth play.example /Password [removed] -authtoken=[removed] /lang en) <>
               "\r\n  somebody@SOMEPC\r\n"

    assert File.read!(Path.join(dir, "log.txt")) == "start: /PASSWORD [removed] /lang en\r\nlog lines\r\n"

    [report] = crash_reports()
    stored = for file <- File.ls!(dir), do: File.read!(Path.join(dir, file))

    for text <- [logged, report.description, inspect(report.context) | stored] do
      refute text =~ ~r/secret/i
    end
  end

  test "the values of /password and /authtoken are removed, however they are written" do
    for {text, expected} <- [
          {"/password hunter2 /lang en", "/password [removed] /lang en"},
          {"/PassWord hunter2", "/PassWord [removed]"},
          {"-password hunter2", "-password [removed]"},
          {"/password=hunter2 /lang en", "/password=[removed] /lang en"},
          {~S(/password "my long pass" /lang en), "/password [removed] /lang en"},
          {~S(/password="my long pass" /lang en), "/password=[removed] /lang en"},
          {~S("/password=my long pass" /lang en), ~S("/password=[removed] /lang en)},
          {~S(/password "my "odd" pass" /lang en), "/password [removed] /lang en"},
          {~S(/password a"b /lang en), "/password [removed] /lang en"},
          {~S(/password "cut off in the), "/password [removed]"},
          {"/authtoken A-b= /password x\r\nnext line", "/authtoken [removed] /password [removed]\r\nnext line"},
          {<<"/password p", 0xE9, "ss /lang en">>, "/password [removed] /lang en"},
          {<<0x96, "password x">>, <<0x96, "password [removed]">>}
        ] do
      assert CrashReport.without_secrets(text) == expected
    end

    # Too long for a command line: the rest of the line goes.
    long = ~S(/password "a ) <> String.duplicate(~S(b" c), 100_000)
    assert CrashReport.without_secrets("first\n" <> long <> "\nlast") == "first\n/password [removed]\nlast"

    for text <- ["the password is wrong", "/passwords x", "/lang en", "", <<0xFF, 0, 1>>] do
      assert CrashReport.without_secrets(text) == text
    end
  end

  test "the removal of secrets needs little memory for a text of line breaks only" do
    text = :binary.copy("\n", 4_000_000) <> "/password secret /lang en"

    words =
      fn ->
        Process.flag(:max_heap_size, %{size: 5_000_000, kill: true, error_logger: false})
        CrashReport.without_secrets(text)
      end
      |> Task.async()
      |> Task.await(30_000)

    assert words == :binary.copy("\n", 4_000_000) <> "/password [removed] /lang en"
  end

  # Searched to its end from each of its dashes, 50,000 of them took 49 seconds; a million boundaries, 2 seconds.
  test "a text of dashes and a body of boundaries cost little time" do
    dashes = :binary.copy("-", 4_000_000)
    boundaries = :binary.copy("--b\r\n\r\n", 8_000_000)
    {time, _} = :timer.tc(fn -> {CrashReport.without_secrets(dashes), CrashReport.whole_parts(boundaries, "b")} end)
    assert time < 5_000_000
  end

  test "a long text part is cut to 4 MB without leaving a secret: the log keeps its end", %{conn: conn} do
    long = :binary.copy("0123456789 line\n", 400_000)
    info = "first\n" <> long
    # The cut of the log falls into the value of an option: the rest of that line goes.
    log = "start /password " <> :binary.copy("s", 4_000_000) <> "ecret\nlast line"

    assert post(conn, "/errors.php", %{"Id" => @id, "Info" => info, "Log" => log}).status == 200
    [dir] = Path.wildcard(Path.join([ClientFiles.crash_reports_dir(), "AB12cd34", "*"]))
    assert File.read!(Path.join(dir, "info.txt")) == binary_part(info, 0, 4_000_000)
    assert File.read!(Path.join(dir, "log.txt")) == "last line"
  end

  test "the 1,001st report is kept: the oldest of the most frequent crash goes", %{conn: conn} do
    root = ClientFiles.crash_reports_dir()
    names = for n <- 1..999, do: "FREQ/20261219T#{101_000 + rem(n, 60) + 100 * rem(div(n, 60), 60)}Z-#{n}"
    [oldest | _] = Enum.sort(names)
    for name <- ["RARE/20261101T101010Z-1" | names], do: File.mkdir_p!(Path.join(root, name))

    assert post(conn, "/errors.php", %{"Id" => @id}).status == 200
    assert [_] = File.ls!(Path.join(root, "AB12cd34"))
    assert [_] = File.ls!(Path.join(root, "RARE"))
    assert length(File.ls!(Path.join(root, "FREQ"))) == 998
    refute File.exists?(Path.join(root, oldest))
    assert [%{context: %{"client_crash" => %{"hash" => "AB12cd34"}}}] = crash_reports()
  end

  test "a storing that raises is answered all the same, and says so in one line without the report" do
    # An address no code can write: the sender's key is worked out once the answer is out.
    conn = %{
      build_conn(:post, "/errors.php", %{"Id" => "Hash=RAISES\r\n"})
      | remote_ip: {1, 2, 3}
    }

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert CrashReport.call(conn, CrashReport.init([])).status == 200
      end)

    assert log =~ "[CrashReport] not kept"
    refute log =~ "RAISES"
    assert crash_reports() == []
  end

  # A report from the address that the front web server names, over loopback.
  defp post_from(address, hash) do
    build_conn()
    |> put_req_header("x-forwarded-for", address)
    |> post("/errors.php", %{"Id" => "Hash=#{hash}\r\n"})
  end

  # The first three groups of an address no other test counts.
  defp network do
    "2001:db8:" <> Integer.to_string(rem(System.unique_integer([:positive, :monotonic]), 65_536), 16)
  end

  test "one sender files 10 new crashes an hour; a further one is kept without a bug report" do
    net = network()
    for n <- 1..10, do: assert(post_from("#{net}:0::#{n}", "CRASH#{n}").status == 200)
    assert length(crash_reports()) == 10

    log = ExUnit.CaptureLog.capture_log(fn -> assert post_from("#{net}:0::11", "CRASH11").status == 200 end)
    assert log =~ "not filed: :rate_limited"
    refute log =~ net
    assert [_] = File.ls!(Path.join(ClientFiles.crash_reports_dir(), "CRASH11"))
    assert length(crash_reports()) == 10

    # One that has its report still joins it, and somebody else's upload files the eleventh.
    assert post_from("#{net}:0::1", "CRASH1").status == 200
    assert [2] = for(%{context: %{"client_crash" => %{"hash" => "CRASH1", "reports" => n}}} <- crash_reports(), do: n)
    assert post_from("#{net}:1::1", "CRASH11").status == 200
    assert length(crash_reports()) == 11
  end

  test "one sender makes room in a full store 10 times an hour, then others still do" do
    root = ClientFiles.crash_reports_dir()
    for n <- 1..1_000, do: File.mkdir_p!(Path.join(root, "FREQ/20261219T101010Z-#{n}"))
    left = fn -> length(File.ls!(Path.join(root, "FREQ"))) end

    # An IPv6 network counts as one sender.
    net = network()
    for n <- 1..10, do: assert(post_from("#{net}:0::#{n}", "CRASH#{n}").status == 200)
    assert left.() == 990

    log = ExUnit.CaptureLog.capture_log(fn -> assert post_from("#{net}:0::11", "CRASH11").status == 200 end)
    assert log =~ "full, and its sender has made room often enough this hour: one dropped"
    refute log =~ net
    assert left.() == 990
    refute File.exists?(Path.join(root, "CRASH11"))
    assert length(crash_reports()) == 10

    assert post_from("#{net}:1::1", "OTHER").status == 200
    assert left.() == 989
    assert [_] = File.ls!(Path.join(root, "OTHER"))
  end

  test "for one upload no more reports go than its sender may still delete" do
    root = ClientFiles.crash_reports_dir()
    address = network() <> "::1"

    # 2 GB, all but 40 bytes in one report (a file with a hole), and two bytes in each of 20.
    File.mkdir_p!(Path.join(root, "OLD/20261101T101010Z-1"))
    {:ok, file} = :file.open(Path.join(root, "OLD/20261101T101010Z-1/dump.dmp"), [:write, :raw])
    {:ok, _} = :file.position(file, 2_000_000_000 - 40)
    :ok = :file.truncate(file)
    :ok = :file.close(file)

    for n <- 11..30 do
      File.mkdir_p!(Path.join(root, "FREQ/20261219T1010#{n}Z-1"))
      File.write!(Path.join(root, "FREQ/20261219T1010#{n}Z-1/id.txt"), "xx")
    end

    left = fn -> length(File.ls!(Path.join(root, "FREQ"))) end

    # Eleven bytes: six go, and one byte stays free. The second would need five more.
    assert post_from(address, "AAAA").status == 200
    assert left.() == 14
    assert post_from(address, "BBBB").status == 200
    assert left.() == 14
    refute File.exists?(Path.join(root, "BBBB"))

    # What was refused is not counted: one that needs four finds them.
    assert post_from(address, "C").status == 200
    assert left.() == 10
    assert [_] = File.ls!(Path.join(root, "C"))
  end

  test "a store with far more reports than its limit still takes a new one, for one old one" do
    root = ClientFiles.crash_reports_dir()
    for n <- 1..1_050, do: File.mkdir_p!(Path.join(root, "FREQ/20261219T101010Z-#{n}"))
    assert post_from(network() <> "::1", "NEW").status == 200
    assert [_] = File.ls!(Path.join(root, "NEW"))
    assert length(File.ls!(Path.join(root, "FREQ"))) == 1_049
  end

  # Its one report is the last of its crash, so it makes no room.
  test "past 2 GB of kept reports one more is dropped, and still answered", %{conn: conn} do
    old = Path.join([ClientFiles.crash_reports_dir(), "OLD", "20261219T221530Z-1"])
    File.mkdir_p!(old)
    # A file with a hole: its size without its disk space.
    {:ok, file} = :file.open(Path.join(old, "dump.dmp"), [:write, :raw])
    {:ok, _} = :file.position(file, 2_000_000_000)
    :ok = :file.truncate(file)
    :ok = :file.close(file)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert post(conn, "/errors.php", %{"Id" => @id}).status == 200
      end)

    assert log =~ "full, and no older report of a frequent crash can make room: one dropped"
    refute File.exists?(Path.join(ClientFiles.crash_reports_dir(), "AB12cd34"))
    assert crash_reports() == []
  end

  test "the whole parts of a body, by name" do
    part = fn name, data -> ~s(--b\r\nContent-Disposition: form-data; name="#{name}"; filename="f"\r\n\r\n#{data}\r\n) end
    body = part.("Id", "id") <> part.("Other", "x") <> part.("Info", "") <> part.("Log", "a\r\n-b\r\n")
    parts = %{"Id" => "id", "Info" => "", "Log" => "a\r\n-b\r\n"}

    assert CrashReport.whole_parts(body <> "--b--\r\n", "b") == parts
    assert CrashReport.whole_parts("preamble\r\n" <> body <> "--b--", "b") == parts
    # Cut off anywhere: only parts with a boundary after them.
    assert CrashReport.whole_parts(body, "b") == Map.delete(parts, "Log")

    for size <- 0..byte_size(body) do
      cut = CrashReport.whole_parts(binary_part(body, 0, size), "b")
      assert cut == Map.take(parts, Map.keys(cut))
    end

    assert CrashReport.whole_parts(body, nil) == %{}
  end

  test "a post with none of the parts keeps nothing, files nothing and is still answered", %{conn: conn} do
    assert post(conn, "/errors.php", %{"other" => "x"}).status == 200
    refute File.exists?(ClientFiles.crash_reports_dir())
    assert crash_reports() == []
  end

  test "a crash files one bug report by the client's system identity, without the machine name", %{conn: conn} do
    assert post(conn, "/errors.php", %{"Id" => @id, "Info" => "stack"}).status == 200

    [report] = crash_reports()
    assert report.account_id == BugReport.client_account_id()
    assert report.character_id == nil
    assert report.area == "other"
    assert report.status == "received"
    assert report.description == "Client crash: FatalError at 0x1400 in WildStar64, build 16042."

    crash = report.context["client_crash"]
    assert crash["hash"] == "AB12cd34"
    assert crash["reports"] == 1
    assert [dir] = crash["dirs"]
    assert File.dir?(Path.join(ClientFiles.crash_reports_dir(), dir))
    refute Map.has_key?(crash, "machine")
    refute inspect(report.context) =~ "Machine"
  end

  test "the same crash again joins its open report; another crash, or a closed one, files a new one", %{conn: conn} do
    assert post(conn, "/errors.php", %{"Id" => @id}).status == 200
    assert post(build_conn(), "/errors.php", %{"Id" => @id}).status == 200

    [report] = crash_reports()
    assert report.context["client_crash"]["reports"] == 2
    assert length(report.context["client_crash"]["dirs"]) == 2

    other = String.replace(@id, "Hash=AB12cd/../34", "Hash=FFEE")
    assert post(build_conn(), "/errors.php", %{"Id" => other}).status == 200
    assert length(crash_reports()) == 2

    {:ok, _} = BugReports.update(report, %{status: "fixed"})
    assert post(build_conn(), "/errors.php", %{"Id" => @id}).status == 200
    assert [%{id: id}, _, %{context: %{"client_crash" => %{"reports" => 1}}}] = crash_reports()
    assert id == report.id
  end

  test "crash reports are not a player's: in no list and under no rate limit", %{conn: conn} do
    assert post(conn, "/errors.php", %{"Id" => @id}).status == 200
    account = BugReport.client_account_id()

    assert BugReports.list_for_account(account) == []
    assert BugReports.count_since(account, ~U[2000-01-01 00:00:00Z]) == 0
    assert BugReports.count_addon_errors_since(account, ~U[2000-01-01 00:00:00Z]) == 0
  end
end
