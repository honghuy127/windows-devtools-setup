# Configuration

| First-install choice | Behavior |
|---|---|
| Default | Authenticated accounts share writable caches and models. Use only for mutually trusted accounts. |
| `-Writers Members -WriterMembers alice,bob` | Restricts writes to the writers group. Check existing group membership separately. |
| `-PrivateCaches` | Uses per-account cache locations. Each account provisions its own browser when needed. |

The wrapper reuses the existing cache mode and writers group. Changing cache mode in place is unsupported. Preserve downloaded data when planning a separate migration. An existing group can contain additional members. Sign out and back in after membership changes.

`-NoDeveloperMode` skips enabling Developer Mode. `-GitAutoCrlf` sets Git's system line-ending preference. `-SharedRepoRoots` adds system-wide trust for repositories below the supplied roots. Only specify directories controlled by trusted users.

The administrator can use `Install-AgentEnv.ps1 -NoDefault` from the installed kit to keep the explicit `agent-python` command without making the venv the default. `-SkipBrowser` leaves browser provisioning separate. See [security guidance](../SECURITY.md).

[Return to the setup guide](../README.md)
