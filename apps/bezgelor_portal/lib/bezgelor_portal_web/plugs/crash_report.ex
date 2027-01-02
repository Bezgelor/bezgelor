defmodule BezgelorPortalWeb.Plugs.CrashReport do
  @moduledoc """
  `POST /errors.php`: the game client's crash and error reports (#2072). The client sends them to
  `http://crash.na.wildstar-online.com/errors.php` (a loader can send that host to this site) as
  `multipart/form-data` with four parts, in this order:

    * `Id` (text): `Program=`, `Build=`, `Type=`, `Address=`, `Hash=`, `Machine=`, `Date=`, `Time=` lines;
    * `Info` (file): a text report, the exception, CPU and modules, a call stack, the Windows user and computer
      name, and the whole command line the client was started with;
    * `Dump` (file): a Windows minidump (the stacks of all threads; all memory only with `/fulldump`);
    * `Log` (file): the game's log.

  Each report is kept under the server's data folder (`BezgelorPortal.ClientFiles`):
  `crash-reports/<hash>/<UTC date and time>-<n>/` with `id.txt`, `info.txt`, `dump.dmp` and `log.txt` (the
  parts it had). `<hash>` is the `Hash=` value (letters and digits only; `unknown` without one), the crash's
  signature, so the reports of one crash are together. The client reads nothing but the status code, and it retries
  a failed upload after 30 s, then doubling. The answer is 200 whether or not the report is kept, so that it does
  not send one again that would be refused again; only an upload that found no free place gets 503. The answer goes out
  as soon as the upload has arrived, and the report is stored after it: storing can wait for another report or for the
  daily clean-up, and the client would wait with it. What cannot be stored gets one line in the log, without its content.
  A server that is killed between the two loses the report, which the client takes for delivered.

  **No password or sign-in token of the command line is stored**: the client takes `/password` and `/authtoken`
  there and writes them into `Info` as they are. `without_secrets/1` removes their values from the text parts
  before they are written. The dump is kept as it is. The parts are read in memory: `Plug.Parsers` would first write
  each file part, as it arrived, to a file in the machine's temporary folder that other accounts can read.

  **Only the server's own account can open a report**, as the privacy page says: the folders are 0700 and the files
  0600, whatever the umask (`BezgelorPortal.ClientFiles.keep_crash_report/4`). A report whose files cannot be made
  private is not kept.

  Each kept report is also a bug report (`BezgelorDb.BugReports`, source `client_crash`, area
  `other`), so crashes reach staff the way players' reports do: one open report per crash hash on this
  server instance, which later uploads of the same crash join (`"reports"` counts them, `"dirs"` names
  their folders). One sender files at most 10 new ones an hour (`BezgelorPortal.RateLimiter.check_new_crash/1`);
  the files of a further crash are kept without one. The upload names no player, so the report is filed by the
  client's system identity (`BezgelorDb.Schema.BugReport.client_account_id/0`) with no character, and the
  `Machine=` line is not copied into it.

  **Anyone can send one, without signing in, so every cost has a limit.** At most two uploads are read at once
  (`BezgelorPortal.CrashUploads`), and each keeps its place until its report is stored; a further one is answered 503
  before its body is read. An upload is at most
  #{div(64_000_000, 1_000_000)} MB, all parts together: one that declares more, or no length, is refused unread. It has
  60 seconds to arrive. Of `Id` and `Info` the first 4 MB are kept, of `Log` the last 4 MB. The body is held in
  memory once and its parts are not copied. At most 1,000 reports and 2 GB of them are kept: past that, the oldest
  report of the most frequent crash makes room for a new one, at most 10 an hour for one sender
  (`BezgelorPortal.RateLimiter.check_crash_room/2`). `BezgelorPortal.CrashReportRetention` does that, and
  deletes a report after 90 days. The connection closes after the answer.

  **The front web server must pass `POST /errors.php` on over plain HTTP** (#2499, deploy/caddy-site.tmpl).
  The client opens its request without WinHTTP's secure flag, whatever its address says, and writes the body as it
  goes, so WinHTTP has no copy to send again after a redirect: the repeated request declares the full
  `Content-Length` and carries no body. While the site redirected plain HTTP to HTTPS, no report arrived.

  **An upload that ends early keeps its whole parts** (#2499). The plug reads the body itself, a kilobyte at a
  time, and when the connection closes first it parses what arrived: the parts that arrived whole are
  kept, and a part cut off is left out (with the last kilobyte read, the closing boundary may be lost
  and the last part with it). `Id` and `Info` come first, so a crash is filed from them even when its dump is
  cut off.
  """
  @behaviour Plug

  import Plug.Conn

  require Logger

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortal.{ClientFiles, CrashReportRetention, CrashUploads, RateLimiter}
  alias BezgelorPortalWeb.ClientIp

  # The plug's options, for tests: a whole upload's bytes, and the time it may take.
  @limits %{max_bytes: 64_000_000, upload_ms: 60_000}
  @max_text_bytes 4_000_000
  @max_part_headers 8_192
  # The client sends four.
  @max_parts 20
  # The body is read this much at a time: a read the connection's close cuts short loses what it had
  # read (Bandit reads exactly the length asked for, `Bandit.HTTP1.Socket.read_data/2`), so an upload
  # that ends early loses at most its last kilobyte.
  @read_bytes 1_024
  @parts %{"Id" => "id.txt", "Info" => "info.txt", "Dump" => "dump.dmp", "Log" => "log.txt"}
  # The `Id` lines a bug report keeps (not `Machine=`, the player's computer name).
  @id_keys ~w(Program Build Type Address)

  @text_parts ~w(Id Info Log)

  # The command line as the client prints it: the arguments with a space between them, one with a space in it in
  # double quotes and nothing escaped. An option starts with `-`, `/` or a dash (bytes 0x96 and 0x97, or the same two
  # in UTF-8). Bytes, not characters: the text has the player's own code page.
  @dash ~S"(?:[-/\x96\x97]|\xE2\x80[\x93\x94])"
  @secret "#{@dash}+(?:password|authtoken)"
  # A quoted value goes on to the quote before the next option, or to the line's end: a quote inside it does not end it.
  @quoted ~S"[^\r\n]*?" <> "(?:\"(?=[ \\t]+\"?#{@dash})|(?=[\\r\\n]|\\z))"
  # Windows allows 32,767 characters in a command line.
  @max_command_line 100_000

  @impl true
  def init(opts), do: Map.merge(@limits, Map.new(opts))

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: ["errors.php"]} = conn, limits) do
    case CrashUploads.enter() do
      {:ok, place} ->
        try do
          {upload, conn} = receive_report(conn, limits)
          conn = answer(conn, 200, "OK")
          keep(upload, conn)
          # The upload's memory goes before its place does.
          :erlang.garbage_collect()
          conn
        after
          CrashUploads.leave(place)
        end

      :busy ->
        Logger.info("[CrashReport] refused: two uploads are being read or stored")
        answer(conn, 503, "Busy")
    end
  end

  def call(conn, _limits), do: conn

  # Closing the connection also keeps the server from reading what is left of a refused body.
  defp answer(conn, status, text) do
    conn
    |> put_resp_header("connection", "close")
    |> put_resp_content_type("text/plain")
    |> send_resp(status, text)
    |> halt()
  rescue
    # The client has gone: nothing to answer.
    _ -> halt(conn)
  end

  # What arrived: `{:parts, map}`, `{:body, iodata}` or nil when it is refused.
  # Parameters given as such (a test's `post/3` with a map): nothing to read.
  defp receive_report(%Plug.Conn{body_params: params} = conn, _limits)
       when not is_struct(params, Plug.Conn.Unfetched),
       do: {{:parts, params}, conn}

  defp receive_report(conn, %{max_bytes: max_bytes, upload_ms: upload_ms}) do
    case declared_length(conn) do
      nil ->
        # In pieces of any size each piece could take its own time.
        Logger.info("[CrashReport] refused: no Content-Length")
        {nil, conn}

      length when length > max_bytes ->
        Logger.info("[CrashReport] refused: over #{max_bytes} bytes")
        {nil, conn}

      length ->
        read_report(conn, length, max_bytes, now() + upload_ms)
    end
  end

  defp read_report(conn, length, max_bytes, deadline) do
    case read_all(conn, [], 0, max_bytes, deadline) do
      {:ok, body, conn} ->
        {{:body, body}, conn}

      {:closed, body, reason} ->
        Logger.info(
          "[CrashReport] the upload ended early (#{IO.iodata_length(body)} of #{length} bytes, #{reason}): " <>
            "keeping its whole parts"
        )

        {{:body, body}, conn}

      {:too_large, conn} ->
        Logger.info("[CrashReport] refused: over #{max_bytes} bytes")
        {nil, conn}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  # The whole body: `{:ok, iodata, conn}`, `{:closed, iodata so far, reason}` when the connection
  # closed first (the server raises) or the time is up, or `{:too_large, conn}`.
  defp read_all(conn, acc, size, max_bytes, deadline) do
    left = deadline - now()

    if left <= 0 do
      {:closed, acc, "too slow"}
    else
      case read_body(conn, length: @read_bytes, read_length: @read_bytes, read_timeout: left) do
        {more?, data, conn} when more? in [:ok, :more] ->
          size = size + byte_size(data)

          cond do
            size > max_bytes -> {:too_large, conn}
            more? == :ok -> {:ok, [acc, data], conn}
            true -> read_all(conn, [acc, data], size, max_bytes, deadline)
          end

        {:error, reason} ->
          {:closed, acc, inspect(reason)}
      end
    end
  rescue
    e -> {:closed, acc, Exception.message(e)}
  catch
    :exit, reason -> {:closed, acc, inspect(reason)}
  end

  # The client has its answer by now. What went wrong is logged by its kind only: an error's message can quote the upload.
  defp keep(nil, _conn), do: :ignored
  defp keep({:parts, parts}, conn), do: store_logged(fn -> parts end, conn)

  defp keep({:body, body}, conn),
    do: store_logged(fn -> body |> IO.iodata_to_binary() |> whole_parts(boundary(conn)) end, conn)

  defp store_logged(parts, conn) do
    store(parts.(), sender: sender(conn))
  rescue
    e ->
      Logger.warning("[CrashReport] not kept: #{inspect(e.__struct__)}")
      :refused
  catch
    kind, _reason ->
      Logger.warning("[CrashReport] not kept: #{kind}")
      :refused
  end

  @doc """
  The parts of a multipart `body` that arrived whole, by name (only the four the client sends): a part is whole when
  the next boundary follows it. Each is a piece of `body` itself, not a copy.
  """
  @spec whole_parts(binary(), String.t() | nil) :: %{String.t() => binary()}
  def whole_parts(_body, nil), do: %{}

  def whole_parts(body, boundary) do
    delimiter = "\r\n--" <> boundary
    <<_, _, first::binary>> = delimiter

    cond do
      String.starts_with?(body, first) -> next_part(body, byte_size(first), delimiter, %{}, @max_parts)
      at = find(body, delimiter, 0) -> next_part(body, at + byte_size(delimiter), delimiter, %{}, @max_parts)
      true -> %{}
    end
  end

  # `at` is just after a boundary: the rest of its line, the part's headers, an empty line, its content.
  defp next_part(_body, _at, _delimiter, parts, 0), do: parts

  defp next_part(body, at, delimiter, parts, left) do
    with false <- at + 2 <= byte_size(body) and binary_part(body, at, 2) == "--",
         line when line != nil <- find(body, "\r\n", at),
         stop when stop != nil <- find(body, delimiter, line) do
      parts =
        with gap when gap != nil <- find(body, "\r\n\r\n", line, min(stop + 2, line + @max_part_headers)),
             name when is_map_key(@parts, name) <- part_name(binary_part(body, line, gap - line)) do
          Map.put(parts, name, binary_part(body, gap + 4, max(stop - gap - 4, 0)))
        else
          _ -> parts
        end

      next_part(body, stop + byte_size(delimiter), delimiter, parts, left - 1)
    else
      _ -> parts
    end
  end

  defp find(body, pattern, from, to \\ nil) do
    case :binary.match(body, pattern, scope: {from, max((to || byte_size(body)) - from, 0)}) do
      {at, _length} -> at
      :nomatch -> nil
    end
  end

  # `Content-Disposition: form-data; name="Info"; filename="..."`
  defp part_name(headers) do
    case Regex.run(~r/^content-disposition:[^;\r\n]*;([^\r\n]*)/im, headers) do
      [_, params] -> Plug.Conn.Utils.params(params)["name"]
      nil -> nil
    end
  end

  @doc """
  `text` without the values of the client's `/password` and `/authtoken` options: in any case, quoted or not, after
  a space, `=` or `:`, or with option and value in one pair of quotes. Where the end of a value is unclear, more is
  removed rather than less.
  """
  @spec without_secrets(binary()) :: binary()
  def without_secrets(text) when is_binary(text) do
    remove_secrets(text, 0, secret_patterns(), [])
  end

  # Only the lines that have such an option are taken out of the text: a text can be nothing but line breaks.
  defp remove_secrets(text, from, patterns, done) do
    case Regex.run(patterns.option, text, return: :index, offset: from) do
      nil ->
        IO.iodata_to_binary([done, binary_part(text, from, byte_size(text) - from)])

      [{at, _length}] ->
        start = line_start(text, at, from)
        stop = find(text, "\n", at) || byte_size(text)
        line = line_without_secrets(binary_part(text, start, stop - start), patterns)
        remove_secrets(text, stop, patterns, [done, binary_part(text, from, start - from), line])
    end
  end

  defp line_start(_text, from, from), do: from

  defp line_start(text, at, from),
    do: if(:binary.at(text, at - 1) == ?\n, do: at, else: line_start(text, at - 1, from))

  defp secret_patterns do
    %{
      # (One dash: a text of dashes would be searched to its end from each of them.)
      option: Regex.compile!(@dash <> "(?:password|authtoken)", "i"),
      # "/password=two words", then: /password "two words", /password word, /password=word
      one_argument: Regex.compile!(~s/"(#{@secret}[ \\t]*[=: \\t])#{@quoted}/, "i"),
      two_arguments:
        Regex.compile!(
          ~s/(?<![^\\s"])(#{@secret}(?:[ \\t]*[=:][ \\t]*|[ \\t]+))(?:"#{@quoted}|[^ \\r\\n]+)/,
          "i"
        )
    }
  end

  # Too long for a command line, and for a search through it: cut after the option.
  defp line_without_secrets(line, patterns) when byte_size(line) > @max_command_line do
    [{at, length}] = Regex.run(patterns.option, line, return: :index)
    binary_part(line, 0, at + length) <> " [removed]"
  end

  defp line_without_secrets(line, patterns) do
    line = Regex.replace(patterns.one_argument, line, ~S("\1[removed]"))
    Regex.replace(patterns.two_arguments, line, ~S(\1[removed]))
  end

  # A long text part: the beginning, where the option stays with what is left of its value, or of the log the end,
  # from a new line on, so that no value stays without its option.
  defp shortened(_field, text) when byte_size(text) <= @max_text_bytes, do: text

  defp shortened("Log", text) do
    case find(text, "\n", byte_size(text) - @max_text_bytes) do
      nil -> ""
      at -> binary_part(text, at + 1, byte_size(text) - at - 1)
    end
  end

  defp shortened(_field, text), do: binary_part(text, 0, @max_text_bytes)

  defp boundary(conn) do
    with [content_type | _] <- get_req_header(conn, "content-type"),
         {:ok, "multipart", "form-data", %{"boundary" => boundary}} <-
           Plug.Conn.Utils.media_type(content_type) do
      boundary
    else
      _ -> nil
    end
  end

  defp declared_length(conn) do
    with [value] <- get_req_header(conn, "content-length"),
         {length, ""} when length >= 0 <- Integer.parse(value) do
      length
    else
      _ -> nil
    end
  end

  # The player's address, which the front web server names, as the other limits by address count it.
  defp sender(conn), do: ClientIp.rate_limit_key(%{address: conn.remote_ip}, conn.req_headers)

  @doc false
  # `:sender` is the key the sender is counted under. `:chmod` sets a file's or folder's mode, as `File.chmod/2` does.
  def store(params, opts \\ [])

  def store(params, opts) when is_map(params) do
    sender = Keyword.get(opts, :sender, "unknown")
    chmod = Keyword.get(opts, :chmod, &File.chmod/2)
    root = ClientFiles.crash_reports_dir()

    files =
      for {field, file} <- @parts, text = params[field], is_binary(text) do
        {file, if(field in @text_parts, do: field |> shortened(text) |> without_secrets(), else: text)}
      end

    dir = Path.join(hash(params["Id"]), stamp())

    may_make_room = &(RateLimiter.check_crash_room(sender, &1) == :ok)

    case files != [] && CrashReportRetention.keep(dir, files, chmod: chmod, may_make_room: may_make_room) do
      false ->
        :ignored

      :ok ->
        Logger.info("[CrashReport] kept #{dir}")
        file_report(params["Id"], dir, sender)
        {:ok, Path.join(root, dir)}

      :full ->
        Logger.warning("[CrashReport] full, and no older report of a frequent crash can make room: one dropped")
        :full

      :refused ->
        Logger.warning("[CrashReport] full, and its sender has made room often enough this hour: one dropped")
        :refused

      {:error, reason} ->
        Logger.error("[CrashReport] not kept, its files could not be written privately: #{inspect(reason)}")
        {:error, reason}
    end
  end

  def store(_params, _opts), do: :ignored

  # Files the kept report as a bug report, or counts it on the open one for the same crash. A
  # failure is logged: the files are kept and the client is answered all the same.
  defp file_report(id, dir, sender) do
    hash = hash(id)

    result =
      case BugReports.open_client_crash(hash) do
        nil -> with :ok <- RateLimiter.check_new_crash(sender), do: BugReports.create(report_attrs(id, hash, dir))
        report -> BugReports.add_client_crash(report, dir)
      end

    with {:error, reason} <- result,
         do: Logger.warning("[CrashReport] not filed: #{inspect(reason_only(reason))}")

    result
  rescue
    e -> Logger.warning("[CrashReport] not filed: #{inspect(e.__struct__)}")
  catch
    # (the files are kept: `store_logged/2` would say that they are not)
    kind, _reason -> Logger.warning("[CrashReport] not filed: #{kind}")
  end

  # A changeset shows what the report says; its errors don't.
  defp reason_only(%Ecto.Changeset{errors: errors}), do: errors
  defp reason_only(reason), do: reason

  defp report_attrs(id, hash, dir) do
    id = is_binary(id) && without_secrets(id)
    fields = for key <- @id_keys, value = id_line(id, key), into: %{}, do: {String.downcase(key), value}

    text =
      "Client crash: #{fields["type"] || "unknown"} at #{fields["address"] || "unknown"} in " <>
        "#{fields["program"] || "the client"}, build #{fields["build"] || "unknown"}."

    %{
      account_id: BugReport.client_account_id(),
      source: "client_crash",
      area: "other",
      description: String.slice(text, 0, BugReport.max_description()),
      context: %{"client_crash" => Map.merge(fields, %{"hash" => hash, "reports" => 1, "dirs" => [dir]})}
    }
  end

  # One `Key=value` line of the Id part, printable and at most 100 characters, or nil.
  defp id_line(id, key) when is_binary(id) do
    with [_, value] <- Regex.run(~r/^#{key}=(.*)$/m, id),
         clean when clean != "" <-
           value |> String.replace(~r/[^\x20-\x7E]/, "") |> String.trim() |> String.slice(0, 100) do
      clean
    else
      _ -> nil
    end
  end

  defp id_line(_id, _key), do: nil

  # `Hash=` of the Id part, letters and digits only.
  defp hash(id) when is_binary(id) do
    with [_, value] <- Regex.run(~r/^Hash=(.*)$/m, id),
         clean when clean != "" <- String.replace(value, ~r/[^A-Za-z0-9]/, "") |> String.slice(0, 64) do
      clean
    else
      _ -> "unknown"
    end
  end

  defp hash(_id), do: "unknown"

  defp stamp do
    now = DateTime.utc_now() |> Calendar.strftime("%Y%m%dT%H%M%SZ")
    "#{now}-#{System.unique_integer([:positive])}"
  end
end
