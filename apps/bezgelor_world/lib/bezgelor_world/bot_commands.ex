defmodule BezgelorWorld.BotCommands do
  @moduledoc """
  `/c bots` (permission `bots.manage`): the world's door to the player bots' staff commands. The bots are an app
  above this one, so the module that answers is named in the configuration:
  `config :bezgelor_world, bot_commands: BezgelorBots.Commands`.
  """

  @doc "Answer `/c bots <args>` typed by the staff member of this session: system lines."
  @callback run(args :: [String.t()], session :: map()) :: [String.t()]

  @spec run([String.t()], map()) :: [String.t()]
  def run(args, session) do
    module = Application.get_env(:bezgelor_world, :bot_commands)

    if module != nil and Code.ensure_loaded?(module),
      do: module.run(args, session),
      else: ["This server runs without bots."]
  end
end
