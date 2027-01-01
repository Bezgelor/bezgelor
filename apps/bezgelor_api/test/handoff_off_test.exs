defmodule BezgelorWorld.Handoff.OffTest do
  @moduledoc """
  The realm handoff (docs/design/test-world.md) is off unless configured, and off changes
  nothing: the world listener is the same child as before, and a session key the world does not
  know is refused without any call to live. (With the settings, the same key is offered to live:
  the control case, so the test can see a call.)
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorProtocol.{Handoff, TcpListener}
  alias BezgelorWorld.TestClient

  defmodule Watch do
    @moduledoc false
    # Stands in for live: tells the test it was called, answers 404 (unknown key).
    def init(pid), do: pid

    def call(conn, pid) do
      send(pid, {:live_called, conn.request_path})

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(404, ~s({"error":"not_found"}))
    end
  end

  @listener [
    host: "0.0.0.0",
    port: 24000,
    handler: BezgelorProtocol.Connection,
    handler_opts: [connection_type: :world],
    name: :world_listener
  ]

  setup do
    saved = Application.fetch_env(:bezgelor_protocol, :handoff)
    Application.delete_env(:bezgelor_protocol, :handoff)

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:bezgelor_protocol, :handoff, value)
        :error -> Application.delete_env(:bezgelor_protocol, :handoff)
      end
    end)

    :ok
  end

  test "without the settings the world listener is started as it always was" do
    refute Handoff.client?()
    refute Handoff.serving?()

    assert BezgelorWorld.Application.world_listener_children(@listener) == [
             {TcpListener, @listener}
           ]

    # A live address alone (no secret) is still off.
    Application.put_env(:bezgelor_protocol, :handoff, url: "http://127.0.0.1:4003")

    assert BezgelorWorld.Application.world_listener_children(@listener) == [
             {TcpListener, @listener}
           ]
  end

  test "with the settings the handoff gate opens the world listener" do
    Application.put_env(:bezgelor_protocol, :handoff,
      secret: String.duplicate("k", 32),
      url: "http://127.0.0.1:4003"
    )

    assert [{DynamicSupervisor, _}, {BezgelorWorld.Handoff.Gate, opts}] =
             BezgelorWorld.Application.world_listener_children(@listener)

    assert opts[:listener] == @listener
  end

  test "an unknown session key is refused without a call to live; with the settings it is offered" do
    name = :"handoff_off_world_#{System.unique_integer([:positive])}"

    start_supervised!(
      TcpListener.child_spec(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: name
      )
    )

    port = TcpListener.get_port(name)
    account = create_account("off")

    # Off: a live address and a way to see calls, but no secret.
    Application.put_env(:bezgelor_protocol, :handoff,
      url: "http://live.invalid",
      req_options: [plug: {Watch, self()}]
    )

    assert refused?(port, account)
    refute_received {:live_called, _}

    # On (the control): the same unknown key goes to live's redeem, which does not know it either.
    Application.put_env(:bezgelor_protocol, :handoff,
      secret: String.duplicate("k", 32),
      url: "http://live.invalid",
      req_options: [plug: {Watch, self()}]
    )

    assert refused?(port, account)
    assert_receive {:live_called, "/internal/handoff/v1/redeem"}, 2_000
  end

  # A refused sign-in ends the connection.
  defp refused?(port, account) do
    port
    |> TestClient.connect()
    |> TestClient.hello_realm(account.id, :crypto.strong_rand_bytes(16), account.email)
    |> TestClient.closed_by_server?(5_000)
  end
end
