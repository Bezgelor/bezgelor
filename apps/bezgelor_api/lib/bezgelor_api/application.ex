defmodule BezgelorApi.Application do
  @moduledoc """
  OTP Application for the REST API server.

  ## Overview

  The API server provides HTTP endpoints for:
  - Server status monitoring
  - Zone information
  - Player statistics

  Listens on port 4002 by default (port 4000 is used by the portal).

  ## Configuration

  Configure in `config/config.exs` or environment variables:

      config :bezgelor_api,
        port: 4002,
        # optional: the address to listen on (default: every interface)
        ip: {127, 0, 0, 1}

  In production `API_PORT` and `API_IP` set them (config/runtime.exs).
  """

  use Application

  require Logger

  @impl true
  def start(_type, _args) do
    port = Application.get_env(:bezgelor_api, :port, 4002)
    ip = Application.get_env(:bezgelor_api, :ip)
    start_server = Application.get_env(:bezgelor_api, :start_server, true)

    children =
      if start_server do
        Logger.info("Starting API Server on port #{port}")

        [
          {Plug.Cowboy,
           scheme: :http,
           plug: BezgelorApi.Router,
           options: [port: port] ++ if(ip, do: [ip: ip], else: [])}
        ]
      else
        Logger.info("API Server disabled (start_server: false)")
        []
      end

    children = children ++ handoff_children() ++ admin_children() ++ runs_children()

    opts = [strategy: :one_for_one, name: BezgelorApi.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @doc """
  The feed of runs (`BezgelorApi.Runs.Router`, docs/design/run-feed.md): none
  unless it is set up (`Bezgelor.Runs.configured?/0`).
  """
  @spec runs_children() :: [{module(), keyword()}]
  def runs_children do
    if Bezgelor.Runs.configured?() do
      {ip, port} = Application.get_env(:bezgelor_runs, :listen, {{127, 0, 0, 1}, 4005})
      Logger.info("Starting the feed of runs on #{:inet.ntoa(ip)}:#{port}")

      [
        {Plug.Cowboy,
         scheme: :http,
         plug: BezgelorApi.Runs.Router,
         ref: BezgelorApi.Runs.Listener,
         # (an answer may take 25 seconds to begin)
         options: [ip: ip, port: port, protocol_options: [idle_timeout: 60_000], transport_options: [num_acceptors: 2, max_connections: 32]]}
      ]
    else
      []
    end
  end

  @doc """
  Live's private handoff listener (`BezgelorApi.Handoff.Router`, docs/design/test-world.md):
  none unless `BezgelorProtocol.Handoff.serving?/0`, so a server without the handoff settings
  starts exactly what it started before.
  """
  @spec handoff_children() :: [module() | {module(), keyword()}]
  def handoff_children do
    if BezgelorProtocol.Handoff.serving?() do
      {ip, port} = Keyword.get(BezgelorProtocol.Handoff.config(), :listen, {{127, 0, 0, 1}, 4003})
      Logger.info("Starting the realm handoff listener on #{:inet.ntoa(ip)}:#{port}")

      [
        BezgelorApi.Handoff.Replay,
        {Plug.Cowboy,
         scheme: :http, plug: BezgelorApi.Handoff.Router, ref: BezgelorApi.Handoff.Listener, options: [ip: ip, port: port]}
      ]
    else
      []
    end
  end

  @doc """
  The admin API's listener (`BezgelorApi.Admin.Router`), on 127.0.0.1 only: none unless
  `BezgelorApi.Admin.enabled?/0`, so a server without its settings starts what it started before.
  """
  @spec admin_children() :: [{module(), keyword()}]
  def admin_children do
    if BezgelorApi.Admin.enabled?() do
      port = BezgelorApi.Admin.port()
      Logger.info("Starting the admin API on 127.0.0.1:#{port}")

      [
        {Plug.Cowboy,
         scheme: :http,
         plug: BezgelorApi.Admin.Router,
         ref: BezgelorApi.Admin.Listener,
         options: [ip: {127, 0, 0, 1}, port: port]}
      ]
    else
      []
    end
  end
end
