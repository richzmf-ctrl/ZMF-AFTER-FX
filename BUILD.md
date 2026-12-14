# Build and install on iPhone

ZMF After FX targets iOS 17 and newer. These are build instructions, not proof of a successful run. GitHub supplies macOS and Xcode remotely. A Mac is unnecessary at home. GitHub receives source code, and the simulator uses generated test media. Keep all personal media out of the repository.

## Unsigned IPA from GitHub

1. Use a repository named ZMF-AFTER-FX. Put the extracted contents at its root, including the hidden .github/workflows directory. GitHub cannot run workflows inside an uploaded archive. Enable Actions in repository settings. A push to any branch runs iOS Build automatically. Pull requests also run iOS Tests.
2. On iPhone, open the repository in Safari, open Actions and select iOS Build. If needed, use Run workflow on a branch containing the source after the workflow is on the default branch. Leave signing off. Use Request Desktop Website if controls are hidden.
3. Check the green build job and the run's commit hash. Review the first failed step if red. Each run prints the Xcode version, generates the icon and Xcode project, runs XCTest on an available simulator and archives the arm64 iPhoneOS release. The script verifies the bundle, architecture, packaged presets and ZIP integrity. Compilation or test failure prevents packaging.
4. Under Artifacts download ZMFAfterFX-unsigned while signed in. In Files tap the ZIP to extract ZMFAfterFX-V0.1.0.ipa and its SHA-256 checksum. Keep the IPA intact. The unsigned file cannot install by itself. Artifacts expire in 14 days or earlier under shorter repository policies.
5. If you already use an authorized device signing service such as [Signulous](https://www.signulous.com/), check its terms and device eligibility. Use its signing dashboard to upload the IPA, sign it for your registered iPhone, then choose Install and confirm the iOS prompt. Only the application needs uploading. A third party receives the IPA and may charge a fee. Service compatibility and certificate availability are untested. If iOS requests [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device), enable it under Settings → Privacy & Security, restart and confirm. Never trust a profile of unknown origin.
6. Open ZMF After FX. Save imported files locally before offline editing. Keep a backup of projects and their media outside the app before reinstalling or changing your signing identity. Re-sign when provisioning expires.

## Optional signing in Actions

Use a private repository because the embedded profile contains device identifiers. Review all source and workflows, restrict collaborator access, protect the default branch and configure the ios-signing environment with reviewers and default-branch-only deployment where available. **Do not place keys, passwords or profiles in chat, issues, source or logs.**

Register your iPhone and the explicit App ID com.zmftech.afterfx with your Apple developer team. Create an Ad Hoc distribution profile for that ID including your device and the certificate whose private key you hold. A matching registered-device development profile is also supported by the script. Use a password-protected PKCS#12 export of the identity. An App Store profile cannot install via this path.

Add these Actions secrets to the protected environment.

| Secret | Value |
| --- | --- |
| IOS_P12_BASE64 | Local base64 encoding of the .p12 including the private key |
| IOS_P12_PASSWORD | Password for that file |
| IOS_PROFILE_BASE64 | Local base64 encoding of the .mobileprovision |

Use single-line Base64, never a web encoder. Manually run iOS Build with signing checked on the default branch. Signing runs separately, checks expiry, ID and identity, embeds the profile, signs, and verifies the signature. The script targets this app without extensions or special entitlements. Missing credentials fail the signing job while preserving the unsigned artifact. Signed artifacts expire in one day. Download ZMFAfterFX-signed and distribute it only to provisioned devices using a trusted registered-device installation channel such as your organization's managed application service. Files alone cannot install a signed IPA. The signed build does not go to Releases or TestFlight.

## Publication and costs

iOS Release requires manual authorization via the publish checkbox on the default branch. It reruns tests and packaging, creates the v0.1.0 tag and publishes an unsigned prerelease. It won't replace an existing tag. Check repository visibility before publication.

GitHub's standard hosted runners are free in public repositories. Private repositories consume the owner's included compute and storage. macOS is more expensive than Linux and usage beyond the allowance may be billed. Review usage and set spending controls before enabling Actions. Runs are subject to concurrency and runtime limits. Runner images and Homebrew versions can change. The job uses macos-15, its default Xcode and installed XcodeGen, installing XcodeGen through Homebrew if absent. There are no Swift package dependencies.

Apple Developer Program membership generally costs USD 99 per year or the local equivalent. Personal Team provisioning through Xcode is temporary and requires a separate installation workflow. No paid AI account or external model installation is needed for the included editing features.

## References

- [GitHub runner software](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md)
- [GitHub Actions billing](https://docs.github.com/en/actions/concepts/billing-and-usage)
- [Actions limits](https://docs.github.com/en/actions/reference/limits)
- [Installing Apple certificates on runners](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications)
- [Apple membership comparison](https://developer.apple.com/support/compare-memberships/)
