defmodule BezgelorPortalWeb.Community do
  @moduledoc """
  Where the website sends people to talk and to report problems.

  The Discord invite comes from one setting, `config :bezgelor_portal,
  :discord_invite_url`, read at runtime from the environment variable
  `DISCORD_INVITE_URL` (`config/runtime.exs`). Invites expire, so it is set just
  before release and changed when the invite changes. While it is unset (or not
  an http(s) URL) `discord_url/0` is `nil`, the pages show no Discord links, and
  their support wording falls back to GitHub issues and the in-game `/c bug`
  command.
  """

  @repo_url "https://github.com/Bezgelor/bezgelor"
  @contact_email "help@bezgelor.com"

  @doc "The Discord invite URL, or `nil` when none is set."
  @spec discord_url() :: String.t() | nil
  def discord_url do
    case Application.get_env(:bezgelor_portal, :discord_invite_url) do
      url when is_binary(url) ->
        url = String.trim(url)
        if String.starts_with?(url, ["https://", "http://"]), do: url, else: nil

      _ ->
        nil
    end
  end

  @doc "Whether a Discord invite is set."
  @spec discord?() :: boolean()
  def discord?, do: discord_url() != nil

  @doc "The GitHub repository."
  def repo_url, do: @repo_url

  @doc "The GitHub issue tracker."
  def issues_url, do: @repo_url <> "/issues"

  @doc """
  The email address for questions and worries about the privacy policy and terms, and for
  copyright notices: private, unlike a GitHub issue.
  """
  def contact_email, do: @contact_email
end
