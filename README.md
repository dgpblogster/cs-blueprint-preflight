# cs-blueprint-preflight

One switch in Microsoft Entra can make Copilot Studio **environment copy**, **environment
restore**, and **agent identity provisioning** fail. The switch belongs to an enterprise
application named **Microsoft Copilot Studio agent identity blueprint**, which Copilot
Studio adds to your tenant by itself. Turn it off and those operations fail with:

```
AADSTS7000112: Application is disabled
```

This repo is a preflight check. It reads the blueprint application's state from Microsoft
Graph and tells you which kind of "off" you have, because there are three kinds and only
one of them is yours to fix.

Companion repo for the post **Copilot Studio | The Switch That Breaks Environment Copy** on
[The Workbench](https://www.theworkbench.blog).

## Why three kinds of off

Microsoft Entra shows a single label, **Activation status: Deactivated**, for three
different conditions, and
[the enterprise application properties reference](https://learn.microsoft.com/entra/identity/enterprise-apps/application-properties#activation-status)
lists them:

| Condition | Graph property | Who can undo it |
|---|---|---|
| Sign-in turned off in your tenant | `accountEnabled = false` | You |
| App registration deactivated | `isDisabled = true` on the app registration | An admin in the app's **home** tenant |
| Microsoft disabled the application | `disabledByMicrosoftStatus` | Nobody in your tenant |

The same page states that "Enabling tenant-local sign-in doesn't override app registration
deactivation or Microsoft disablement." So flipping the switch back on fixes the first row
and does nothing for the other two.

The blueprint is a Microsoft first-party application, so its app registration lives in
Microsoft's tenant, not yours. **You cannot read row two from your own tenant at all.** This
script reads rows one and three, and says so plainly rather than guessing.

## What it reports

| Exit code | State | Meaning |
|---|---|---|
| 0 | `OK` | Safe to copy, restore, or provision. |
| 2 | `SIGNIN_DISABLED` | `accountEnabled = false`. You can fix this. |
| 3 | `DISABLED_BY_MICROSOFT` | You cannot fix this from your tenant. |
| 4 | `NOT_PROVISIONED` | No blueprint here yet. Nothing to do. |
| 1 | `ERROR` | Auth, network, or an unexpected response. |

The exit codes are the point: this is meant to sit in front of an environment copy in a
pipeline, so a bad state stops the job instead of producing a confusing failure twenty
minutes later.

## Run it against your tenant

You need PowerShell 7+ and a Microsoft Graph token with `Application.Read.All` or
`Directory.Read.All`.

```powershell
# Any way of getting a Graph token works. With the Azure CLI:
$tok = (az account get-access-token --resource https://graph.microsoft.com `
        --query accessToken -o tsv)

./preflight.ps1 -AccessToken $tok
```

Or set `GRAPH_TOKEN` and pass nothing. Add `-Json` for one JSON object instead of text.

A healthy tenant prints:

```
Blueprint application : 25664c89-cea5-4ab6-b924-a54fd8a19ae0
Display name          : Microsoft Copilot Studio agent identity blueprint
State                 : OK
Copy / restore        : Safe to copy, restore, or provision.
Recovery              : None needed.
```

## Run it without a tenant

The four states are reproducible offline. `mock/graph_mock.py` serves the one Graph call
the script makes, and the test driver runs the script against each state and checks the
exit code.

```bash
python tests/run_tests.py
```

Measured on 2026-12-01, PowerShell 7.7.0 and Python 3.13.15:

```
mock state        exit  reported state          result
------------------------------------------------------------
ok                0     OK                      PASS
signin_disabled   2     SIGNIN_DISABLED         PASS
msft_disabled     3     DISABLED_BY_MICROSOFT   PASS
absent            4     NOT_PROVISIONED         PASS

4/4 cases passed
```

The disabled case prints the recovery path along with the verdict:

```
State                 : SIGNIN_DISABLED
Copy / restore        : WILL FAIL with AADSTS7000112.
Conditions detected   :
  - Tenant sign-in disablement: accountEnabled = false
Recovery              : Entra admin center > Entra ID > Enterprise apps > All applications >
                        Microsoft Copilot Studio agent identity blueprint > Properties.
                        Set 'Enabled for users to sign-in?' to Yes, Save, then retry.
```

## What this does not do

- **It does not change anything.** Every call is a read. Fixing the switch is a deliberate
  admin action and it stays that way.
- **It does not check the app registration.** As above, that object is not in your tenant.
- **It has not been run against a live tenant by me.** Every number above came from the
  mock. The Graph call it makes is one documented `GET`, and the properties it reads are
  the ones the Entra reference names, but the live path is untested and I would rather say
  so than imply otherwise.

## Files

| Path | What it is |
|---|---|
| [preflight.ps1](preflight.ps1) | The check. One Graph read, four verdicts, five exit codes. |
| [mock/graph_mock.py](mock/graph_mock.py) | Stand-in for the one Graph call, so the logic runs offline. |
| [mock/fixtures/](mock/fixtures) | The three response bodies. The fourth state is a 404. |
| [tests/run_tests.py](tests/run_tests.py) | Runs all four states and checks the exit codes. |

Issues and pull requests are closed. This is a lab that accompanies a blog post, not a
maintained project.
