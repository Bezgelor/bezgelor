defmodule BezgelorPortalWeb.CrashUploadSocketTest do
  @moduledoc """
  GitHub #2499: crash uploads (`POST /errors.php`) over a real socket, as Bandit serves them behind the
  front web server. Production refused every upload with "Unrecoverable error: closed", and the front
  web server logged the body ending before its `Content-Length` (about 239,000 bytes): the connection
  closed mid-upload. A report whose upload ends early keeps the parts that arrived whole (`Id` and
  `Info` come first). Changes the environment, so not async.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.{ClientFiles, CrashReportRetention, RateLimiter}

  defmodule Site do
    @moduledoc false
    use Plug.Builder
    plug BezgelorPortalWeb.Plugs.CrashReport
    plug :not_found

    def not_found(conn, _opts), do: conn |> send_resp(404, "") |> halt()
  end

  # The same with limits a test can reach.
  defmodule SmallSite do
    @moduledoc false
    use Plug.Builder
    plug BezgelorPortalWeb.Plugs.CrashReport, max_bytes: 300_000, upload_ms: 700
  end

  @boundary "----WildStarCrashBoundary7d1"
  @id "Program=WildStar64\r\nBuild=16042\r\nType=FatalError\r\nAddress=0x1400\r\nHash=EF56\r\nMachine=X\r\n"

  setup tags do
    :ok = BezgelorDb.DataCase.checkout_sandbox(tags)

    # Every test's uploads come from this address.
    for limit <- ~w(crash_new crash_room), do: Hammer.delete_buckets("#{limit}:127.0.0.1")

    home = Path.join(System.tmp_dir!(), "client-files-#{System.unique_integer([:positive])}")
    File.mkdir_p!(home)
    previous = System.get_env("XDG_DATA_HOME")
    System.put_env("XDG_DATA_HOME", home)

    on_exit(fn ->
      if previous,
        do: System.put_env("XDG_DATA_HOME", previous),
        else: System.delete_env("XDG_DATA_HOME")

      File.rm_rf!(home)
    end)

    server = start_supervised!({Bandit, plug: Site, ip: :loopback, port: 0, startup_log: false})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{port: port}
  end

  defp part(name, filename, body) do
    disposition =
      if filename,
        do: ~s(form-data; name="#{name}"; filename="#{filename}"),
        else: ~s(form-data; name="#{name}")

    "--#{@boundary}\r\nContent-Disposition: #{disposition}\r\n" <>
      if(filename, do: "Content-Type: application/octet-stream\r\n", else: "") <>
      "\r\n" <> body <> "\r\n"
  end

  # The four parts in the client's order, about 240 KB in all.
  defp body(id \\ @id) do
    part("Id", nil, id) <>
      part("Info", "info.txt", "Exception: access violation\r\nCall stack:\r\n") <>
      part("Dump", "crash.dmp", "MDMP" <> :binary.copy(<<0xAB>>, 200_000)) <>
      part("Log", "log.txt", :binary.copy("log line\r\n", 3_500)) <>
      "--#{@boundary}--\r\n"
  end

  # Sends `sent` as the body of a request that declares `declared` bytes, then closes the client's side. `headers` are
  # further header lines.
  defp upload(port, sent, declared, headers \\ "") do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    head =
      "POST /errors.php HTTP/1.1\r\nHost: crash.na.wildstar-online.com\r\n" <>
        "Content-Type: multipart/form-data; boundary=#{@boundary}\r\n" <>
        "Content-Length: #{declared}\r\nConnection: Keep-Alive\r\n#{headers}\r\n"

    :ok = :gen_tcp.send(socket, head <> sent)
    :ok = :gen_tcp.shutdown(socket, :write)
    answer = :gen_tcp.recv(socket, 0, 5_000)
    :gen_tcp.close(socket)
    answer
  end

  # The report's directory. Call it after `filed/0`: the plug writes the files, then files the
  # report, and an upload that ends early gets no answer to wait for, so the directory can exist
  # before its files do.
  defp kept do
    assert [dir] = Path.wildcard(Path.join([ClientFiles.crash_reports_dir(), "EF56", "*"]))
    dir
  end

  defp crash_reports, do: Repo.all(from(r in BugReport, where: r.source == "client_crash"))

  # The report is filed after its files are kept.
  defp filed(deadline \\ System.monotonic_time(:millisecond) + 5_000) do
    case crash_reports() do
      [] ->
        if System.monotonic_time(:millisecond) > deadline do
          []
        else
          Process.sleep(20)
          filed(deadline)
        end

      reports ->
        reports
    end
  end

  # The front web server passes the upload on over loopback and names the player's address, so its own address must
  # not be what is counted: all players would share one limit.
  test "the sender counted is the player's address, not the front web server's", %{port: port} do
    [used_up, other] = for n <- [1, 2], do: "198.51.100.#{n}"
    for address <- ["127.0.0.1", used_up], _ <- 1..10, do: RateLimiter.check_new_crash(address)

    on_exit(fn ->
      for address <- ["127.0.0.1", used_up, other], do: Hammer.delete_buckets("crash_new:#{address}")
    end)

    send = fn address, hash ->
      body = body(String.replace(@id, "EF56", hash))
      answer = upload(port, body, byte_size(body), "X-Forwarded-For: #{address}\r\nX-Forwarded-Proto: https\r\n")
      assert {:ok, "HTTP/1.1 200" <> _} = answer
      assert taken?(0)
      for report <- crash_reports(), do: report.context["client_crash"]["hash"]
    end

    assert send.(used_up, "AA11") == []
    assert send.(other, "BB22") == ["BB22"]
  end

  test "a whole upload of about 240 KB is kept with its four parts and answered 200", %{
    port: port
  } do
    body = body()
    assert {:ok, "HTTP/1.1 200" <> _} = upload(port, body, byte_size(body))

    assert [_] = filed()
    dir = kept()
    assert File.read!(Path.join(dir, "id.txt")) == @id
    assert File.stat!(Path.join(dir, "dump.dmp")).size == 200_004
  end

  # The read the close cuts short loses its kilobyte, and with it the closing boundary: the parts
  # before the last are whole.
  test "an upload that ends before its Content-Length keeps its whole parts", %{port: port} do
    body = body()
    upload(port, body, byte_size(body) + 1_500)

    assert [_] = filed()
    dir = kept()
    assert File.read!(Path.join(dir, "id.txt")) == @id
    assert File.stat!(Path.join(dir, "dump.dmp")).size == 200_004
  end

  test "an upload cut off in the dump keeps Id and Info and files the report", %{port: port} do
    body = body()
    {cut, _} = :binary.match(body, "MDMP")
    upload(port, binary_part(body, 0, cut + 50_000), byte_size(body))

    assert [%BugReport{description: "Client crash: FatalError at 0x1400" <> _}] = filed()
    dir = kept()
    assert File.read!(Path.join(dir, "id.txt")) == @id

    assert File.read!(Path.join(dir, "info.txt")) ==
             "Exception: access violation\r\nCall stack:\r\n"

    refute File.exists?(Path.join(dir, "dump.dmp"))
    refute File.exists?(Path.join(dir, "log.txt"))
  end

  # `Plug.Parsers` writes a file part to the temporary folder as it arrived, password and all, readable by every
  # account, and deletes it when the connection ends.
  test "no copy of an upload is left in the temporary folder, also while its connection is open", %{port: port} do
    marker = "marker-#{System.unique_integer([:positive])}"

    body =
      part("Id", nil, @id) <>
        part("Info", "info.txt", "  C:\\W.exe /password #{marker} /lang en\r\n") <>
        part("Dump", "crash.dmp", "MDMP") <> "--#{@boundary}--\r\n"

    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])

    :ok =
      :gen_tcp.send(
        socket,
        "POST /errors.php HTTP/1.1\r\nHost: crash.na.wildstar-online.com\r\n" <>
          "Content-Type: multipart/form-data; boundary=#{@boundary}\r\n" <>
          "Content-Length: #{byte_size(body)}\r\nConnection: Keep-Alive\r\n\r\n" <> body
      )

    assert {:ok, "HTTP/1.1 200" <> _} = :gen_tcp.recv(socket, 0, 5_000)

    copies =
      for file <- Path.wildcard(Path.join(System.tmp_dir!(), "plug-*/*")),
          match?({:ok, _}, File.read(file)) and File.read!(file) =~ marker,
          do: {Path.basename(file), Integer.to_string(File.stat!(file).mode, 8)}

    assert copies == []
    assert taken?(0)
    assert File.read!(Path.join(kept(), "info.txt")) == "  C:\\W.exe /password [removed] /lang en\r\n"
    :gen_tcp.close(socket)
  end

  defp small_site do
    server =
      start_supervised!({Bandit, plug: SmallSite, ip: :loopback, port: 0, startup_log: false}, id: :small)

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    port
  end

  defp head(length) do
    "POST /errors.php HTTP/1.1\r\nHost: crash.na.wildstar-online.com\r\n" <>
      "Content-Type: multipart/form-data; boundary=#{@boundary}\r\n" <>
      length <> "Connection: Keep-Alive\r\n\r\n"
  end

  # An upload that has sent its headers and `sent`, and waits.
  defp begin(port, sent, declared) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    :ok = :gen_tcp.send(socket, head("Content-Length: #{declared}\r\n") <> sent)
    socket
  end

  defp status(socket, wait \\ 5_000) do
    with {:ok, "HTTP/1.1 " <> <<status::binary-3, _::binary>>} <- :gen_tcp.recv(socket, 0, wait), do: status
  end

  # How many places are taken (`BezgelorPortal.CrashUploads`).
  defp taken?(n, left \\ 5_000) do
    cond do
      MapSet.size(:sys.get_state(BezgelorPortal.CrashUploads)) == n ->
        true

      left <= 0 ->
        false

      true ->
        Process.sleep(10)
        taken?(n, left - 10)
    end
  end

  test "two uploads at most are read at once: a third is answered 503 before it sends its body", %{port: port} do
    body = body()
    half = binary_part(body, 0, 100_000)
    rest = binary_part(body, 100_000, byte_size(body) - 100_000)
    assert taken?(0)

    [first, second] = for _ <- 1..2, do: begin(port, half, byte_size(body))
    assert taken?(2)
    assert status(begin(port, "", byte_size(body))) == "503"
    assert crash_reports() == []

    # A finished upload gives its place back, and so does one whose connection drops.
    :ok = :gen_tcp.send(first, rest)
    assert status(first) == "200"
    assert taken?(1)
    :gen_tcp.close(second)
    assert taken?(0)
    assert {:ok, "HTTP/1.1 200" <> _} = upload(port, body, byte_size(body))
    assert taken?(0)
  end

  # Another process holds the store: a report that takes long, or the daily clean-up.
  defp hold_the_store do
    test = self()

    holder =
      spawn_link(fn ->
        :global.trans(
          {CrashReportRetention, self()},
          fn ->
            send(test, :held)
            receive do: (:let_go -> :ok)
          end,
          [node()]
        )
      end)

    assert_receive :held, 5_000
    holder
  end

  test "the answer does not wait for the store, and the upload keeps its place until it is stored",
       %{port: port} do
    holder = hold_the_store()
    body = body()

    for n <- 1..2 do
      assert {:ok, "HTTP/1.1 200" <> _} = upload(port, body, byte_size(body))
      assert taken?(n)
    end

    # Two at most, also while they wait to be stored.
    assert status(begin(port, "", byte_size(body))) == "503"
    assert crash_reports() == []
    assert Path.wildcard(Path.join(ClientFiles.crash_reports_dir(), "EF56/*")) == []

    send(holder, :let_go)
    # (`:global` looks for the lock again after up to some seconds)
    assert taken?(0, 20_000)

    assert crash_reports()
           |> Enum.map(&(&1.context["client_crash"]["reports"] || 1))
           |> Enum.sum() == 2

    assert length(Path.wildcard(Path.join(ClientFiles.crash_reports_dir(), "EF56/*"))) == 2
  end

  test "a report that cannot be stored is answered, and gets one line in the log without its content",
       %{port: port} do
    # A file where the folder of the reports belongs.
    File.mkdir_p!(Path.dirname(ClientFiles.crash_reports_dir()))
    File.write!(ClientFiles.crash_reports_dir(), "")
    body = body()

    logged =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, "HTTP/1.1 200" <> _} = upload(port, body, byte_size(body))
        assert taken?(0)
      end)

    assert length(String.split(logged, "[CrashReport]")) == 2
    assert logged =~ "[CrashReport] not kept"
    refute logged =~ ~r/access violation|Machine|EF56|MDMP|log line/
    assert crash_reports() == []
  end

  test "an upload that cannot be read gives its place back", %{port: port} do
    for body <- ["", "no boundary at all", "--#{@boundary}", "--#{@boundary}\r\n\r\n--#{@boundary}--"] do
      assert {:ok, "HTTP/1.1 200" <> _} = upload(port, body, byte_size(body))
      assert taken?(0)
    end

    assert crash_reports() == []
  end

  test "a slow upload is ended after its time, though it keeps sending, and its whole parts are kept" do
    body = body()
    {cut, _} = :binary.match(body, "MDMP")
    # Some of the dump goes too: the read the end cuts short loses its kilobyte.
    socket = begin(small_site(), binary_part(body, 0, cut + 50_000), byte_size(body))
    assert taken?(1)

    # A byte every 20 ms: no single read waits long.
    sender =
      spawn_link(fn ->
        for _ <- 1..400 do
          :gen_tcp.send(socket, "M")
          Process.sleep(20)
        end
      end)

    started = System.monotonic_time(:millisecond)
    assert taken?(0)
    assert System.monotonic_time(:millisecond) - started < 2_500
    Process.unlink(sender)
    Process.exit(sender, :kill)

    assert [_] = filed()
    assert Enum.sort(File.ls!(kept())) == ["id.txt", "info.txt"]
  end

  test "the size limit counts all parts together, and one over it is refused unread" do
    port = small_site()

    over =
      part("Id", nil, @id) <>
        part("Dump", "crash.dmp", :binary.copy("x", 160_000)) <>
        part("Log", "log.txt", :binary.copy("y", 160_000)) <> "--#{@boundary}--\r\n"

    # Only the headers are sent: an answer within the time limit means that nothing was waited for.
    assert status(begin(port, "", byte_size(over)), 500) == "200"
    assert taken?(0)

    # Without a length the limits could not hold, so such an upload is refused too.
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    chunk = part("Id", nil, @id) <> "--#{@boundary}--\r\n"

    :ok =
      :gen_tcp.send(
        socket,
        head("Transfer-Encoding: chunked\r\n") <>
          Integer.to_string(byte_size(chunk), 16) <> "\r\n" <> chunk <> "\r\n0\r\n\r\n"
      )

    assert status(socket) == "200"
    assert taken?(0)
    assert crash_reports() == []
    refute File.exists?(ClientFiles.crash_reports_dir())
  end
end
