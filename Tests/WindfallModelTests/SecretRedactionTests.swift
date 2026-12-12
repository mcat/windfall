import Foundation
import Testing
import WindfallKit

/// Fake secrets for the redaction tables. Each is split in two so that a
/// secret scanner reading this file finds no whole token.
enum FakeSecret {
    static let awsAccessKey = "AKIA" + "Z7QX4LMNB2RT6YWE"
    static let awsSecretKey = "wJalrXUtnFEMI/K7MDENG" + "/bPxRfiCYEXAMPLEKEY"
    static let githubToken = "ghp_" + "aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3z5A"
    static let githubPAT = "github_pat_" + "11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQR"
    static let gitlabToken = "glpat-" + "x9Yz8Wv7Ut6Sr5Qp4On3"
    static let slackToken = "xoxb-" + "123456789012-1234567890123-AbCdEfGhIjKlMnOpQrStUvWx"
    static let slackWebhookPath = "T0123ABCD/B0456EFGH/" + "Zx9Yw8Vu7Ts6Rq5Po4Nm3Lk2"
    static let openAIKey = "sk-" + "proj-Q8x2Lr7Tn4Vw9Yb3Kd6Fh1Jm5Pq0Rs8Uz"
    static let openAILegacy = "sk-" + "Ab12Cd34Ef56Gh78Ij90Kl12Mn34Op56Qr78St90Uv12Wx34"
    static let anthropicKey = "sk-ant-" + "api03-Zq9Xw8Ve7Ut6Sr5Qp4On3Ml2Kj1Ih0Gf"
    static let googleKey = "AIza" + "SyB1c2D3e4F5g6H7i8J9k0L1m2N3o4P5q6R"
    static let stripeKey = "sk_live_" + "51Habcdefghijklmnop1234"
    static let npmToken = "npm_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
    static let hfToken = "hf_" + "AbCdEfGhIjKlMnOpQrStUvWxYz123456"
    static let jwt = "eyJhbGciOiJIUzI1NiJ9" + ".eyJzdWIiOiIxMjM0In0.dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    static let bearer = "Zm9vYmFy" + "MTIzNDU2Nzg5MA-abc_xyz"
    static let privateKey = "-----BEGIN OPENSSH " + "PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ\nAAAAAAAB\n-----END OPENSSH PRIVATE KEY-----"
    /// A key cut before its END line, as in a stdin excerpt.
    static let privateKeyCut = "-----BEGIN OPENSSH " + "PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ\nAAAAAAAB"
    static let dockerToken = "dckr_pat_" + "Ab3dE5fG7hJ9kL1mN3pQ5rS7tU9"
}

@Suite struct SecretRedactionTests {
    typealias S = FakeSecret

    /// Text with secrets, and what redaction must make of it.
    static let positives: [(String, String)] = [
        ("export AWS_ACCESS_KEY_ID=\(S.awsAccessKey)", "export AWS_ACCESS_KEY_ID=<redacted-aws-access-key>"),
        ("aws_secret_access_key = \(S.awsSecretKey)", "aws_secret_access_key = <redacted-aws-secret-key>"),
        ("export AWS_SECRET_ACCESS_KEY=\(S.awsSecretKey)", "export AWS_SECRET_ACCESS_KEY=<redacted-aws-secret-key>"),
        ("git remote add origin https://\(S.githubToken)@github.com/o/r.git", "git remote add origin https://<redacted-github-token>@github.com/o/r.git"),
        ("gh auth login --with-token <<< \(S.githubPAT)", "gh auth login --with-token <<< <redacted-github-token>"),
        ("curl --header \"PRIVATE-TOKEN: \(S.gitlabToken)\" https://gitlab.com/api/v4/projects", "curl --header \"PRIVATE-TOKEN: <redacted-gitlab-token>\" https://gitlab.com/api/v4/projects"),
        ("SLACK_BOT_TOKEN=\(S.slackToken) node bot.js", "SLACK_BOT_TOKEN=<redacted-slack-token> node bot.js"),
        ("curl -X POST https://hooks.slack.com/services/\(S.slackWebhookPath) -d @msg.json", "curl -X POST https://hooks.slack.com/services/<redacted-slack-webhook> -d @msg.json"),
        ("OPENAI_API_KEY=\(S.openAIKey) python app.py", "OPENAI_API_KEY=<redacted-openai-key> python app.py"),
        ("use key \(S.openAILegacy) for the old account", "use key <redacted-openai-key> for the old account"),
        ("export ANTHROPIC_API_KEY=\(S.anthropicKey)", "export ANTHROPIC_API_KEY=<redacted-anthropic-key>"),
        ("curl 'https://maps.googleapis.com/maps/api/geocode/json?key=\(S.googleKey)'", "curl 'https://maps.googleapis.com/maps/api/geocode/json?key=<redacted-google-api-key>'"),
        ("stripe charges list --api-key \(S.stripeKey)", "stripe charges list --api-key <redacted-stripe-key>"),
        ("npm config set //registry.npmjs.org/:_authToken=\(S.npmToken)", "npm config set //registry.npmjs.org/:_authToken=<redacted-npm-token>"),
        ("huggingface-cli login --token \(S.hfToken)", "huggingface-cli login --token <redacted-huggingface-token>"),
        ("curl -H 'Authorization: Bearer \(S.jwt)' https://api.example.com/me", "curl -H 'Authorization: Bearer <redacted-jwt>' https://api.example.com/me"),
        ("curl -H \"Authorization: Bearer \(S.bearer)\" https://api.example.com", "curl -H \"Authorization: Bearer <redacted-authorization>\" https://api.example.com"),
        ("curl -H 'Authorization: Basic YWxpY2U6aHVudGVyMg==' https://x.example.com", "curl -H 'Authorization: Basic <redacted-authorization>' https://x.example.com"),
        ("curl --oauth2-bearer \(S.bearer) https://api.example.com", "curl --oauth2-bearer <redacted-bearer-token> https://api.example.com"),
        ("cat key.txt\n\(S.privateKey)\ndone", "cat key.txt\n<redacted-private-key>\ndone"),
        ("-----BEGIN RSA " + "PRIVATE KEY-----\nMIIEowIBAAKCAQEA\nqZx0Tv8", "<redacted-private-key>"),
        // A key with no END line ends at the first line that is not key material (review of item 11).
        (S.privateKeyCut + "\nrequest: count the lines in a.txt", "<redacted-private-key>\nrequest: count the lines in a.txt"),
        (S.privateKeyCut + "\n</shell-data>\n\nrequest: x", "<redacted-private-key>\n</shell-data>\n\nrequest: x"),
        (S.privateKeyCut + "\n... (cut to fit) ...\ntail", "<redacted-private-key>\n... (cut to fit) ...\ntail"),
        ("-----BEGIN RSA " + "PRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,ABCDEF\n\nMIIEowIBAAKCAQEA\nqZx0\nnext line here",
         "<redacted-private-key>\nnext line here"),
        // Shapes the first rules missed (review of item 11).
        ("echo 'hunter2' | sudo -S softwareupdate -i -a", "echo '<redacted-password>' | sudo -S softwareupdate -i -a"),
        ("printf '%s\\n' hunter2 | sudo -k -S ls", "printf '%s\\n' <redacted-password> | sudo -k -S ls"),
        ("gpg --batch --passphrase hunter2 -d secrets.gpg", "gpg --batch --passphrase <redacted-password> -d secrets.gpg"),
        ("htpasswd -b .htpasswd admin hunter2", "htpasswd -b .htpasswd admin <redacted-password>"),
        ("htpasswd -c -b .htpasswd admin hunter2", "htpasswd -c -b .htpasswd admin <redacted-password>"),
        ("openssl enc -aes-256-cbc -k hunter2 -in a -out b", "openssl enc -aes-256-cbc -k <redacted-password> -in a -out b"),
        ("smbclient -U admin%hunter2 //nas/share", "smbclient -U admin%<redacted-password> //nas/share"),
        ("curl -u :abc123def456 https://x.example.com", "curl -u :<redacted-password> https://x.example.com"),
        ("curl -H 'Cookie: session=abc123; theme=dark' https://x.example.com", "curl -H 'Cookie: <redacted-cookie>' https://x.example.com"),
        ("curl -b 'session=abc123' https://x.example.com", "curl -b '<redacted-cookie>' https://x.example.com"),
        ("docker login -u alice --password-stdin <<< \(S.dockerToken)", "docker login -u alice --password-stdin <<< <redacted-docker-token>"),
        ("DB_PASSWORD=hunter2 npm start", "DB_PASSWORD=<redacted-secret> npm start"),
        ("export GITHUB_TOKEN='abc 123 def'", "export GITHUB_TOKEN='<redacted-secret>'"),
        ("password: correct-horse-battery", "password: <redacted-secret>"),
        (#"{"client_secret": "s3cr3t-value", "name": "app"}"#, #"{"client_secret": "<redacted-secret>", "name": "app"}"#),
        ("curl -d 'user=bob&password=hunter2' https://x.example.com/login", "curl -d 'user=bob&password=<redacted-secret>' https://x.example.com/login"),
        ("curl -H 'X-Api-Key: 9f8e7d6c5b4a' https://api.example.com", "curl -H 'X-Api-Key: <redacted-secret>' https://api.example.com"),
        ("mysql -u root -pS3cretPass! shop", "mysql -u root -p<redacted-password> shop"),
        ("sudo mysqldump -u admin -p'my pass' db > db.sql", "sudo mysqldump -u admin -p'<redacted-password>' db > db.sql"),
        ("sshpass -p hunter2 ssh deploy@10.0.0.5", "sshpass -p <redacted-password> ssh deploy@10.0.0.5"),
        ("zip -P hunter2 secrets.zip notes.txt", "zip -P <redacted-password> secrets.zip notes.txt"),
        ("7z x -pHunter2 data.7z", "7z x -p<redacted-password> data.7z"),
        ("redis-cli -h cache -a hunter2 ping", "redis-cli -h cache -a <redacted-password> ping"),
        ("docker login -u alice -p hunter2 registry.example.com", "docker login -u alice -p <redacted-password> registry.example.com"),
        ("security add-generic-password -a alice -s api -w hunter2", "security add-generic-password -a alice -s api -w <redacted-password>"),
        ("curl -u alice:hunter2 https://x.example.com", "curl -u alice:<redacted-password> https://x.example.com"),
        ("openssl enc -aes-256-cbc -in a -out b -pass pass:hunter2", "openssl enc -aes-256-cbc -in a -out b -pass pass:<redacted-password>"),
        ("psql --password=hunter2 -h db", "psql --password=<redacted-password> -h db"),
        ("wget --password hunter2 https://x.example.com/f", "wget --password <redacted-password> https://x.example.com/f"),
        ("git clone https://alice:hunter2@git.example.com/team/repo.git", "git clone https://alice:<redacted-url-password>@git.example.com/team/repo.git"),
        ("psql postgres://app:pa55word@localhost:5432/shop", "psql postgres://app:<redacted-url-password>@localhost:5432/shop"),
        ("git push https://alice:\(S.githubToken)@github.com/o/r.git", "git push https://alice:<redacted-github-token>@github.com/o/r.git"),
    ]

    /// Ordinary text that must come back unchanged.
    static let negatives: [String] = [
        "ls -la ~/Documents",
        "find . -type f -name '*.log' -size +10M",
        "git show 3f9a2c1d8e7b6a5f4c3d2e1f0a9b8c7d6e5f4a3b",
        "git log --oneline 3f9a2c1..HEAD",
        "git reset --hard HEAD~1",
        "diskutil info 7C3A1E2B-9D4F-4E8A-B6C5-1F2E3D4C5B6A",
        "uuidgen # 123e4567-e89b-12d3-a456-426614174000",
        "echo aGVsbG8gd29ybGQ= | base64 -d",
        "echo 'SGVsbG8gV29ybGQhIFRoaXMgaXMgYSB0ZXN0IG9mIGJhc2U2NA==' | base64 --decode",
        "shasum -a 256 archive.tar.gz # e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "mkdir -p ~/Desktop/Screenshots",
        "cp -p a.txt b.txt",
        "ps -o pid,etime -p 1234",
        "docker run -p 8080:80 nginx",
        "mysql -u root -p shop",
        "ssh -p 2222 deploy@10.0.0.5",
        "curl -u alice https://x.example.com",
        "curl -H \"Authorization: Bearer $API_TOKEN\" https://api.example.com/v1/me",
        "curl -H 'Authorization: Bearer <token>' https://api.example.com",
        "call an API with a bearer token",
        "export TOKEN_FILE=~/token.txt",
        "export HISTSIZE=10000",
        "rg -n --hidden -g '!.git' 'password' .",
        "grep -c 'password=' a.ini && grep 'x' b.ini",
        "security find-generic-password -s api -w",
        "printf '%s' 'user:secret' | base64",
        "zip -er secrets.zip secrets",
        "make a password protected zip of the secrets folder",
        "ssh git@github.com",
        "git clone git@github.com:o/r.git",
        "open http://localhost:8080/admin",
        "ssh://git@host:22/repo.git",
        "pip install scikit-learn",
        "cd sk-learn-notes-for-the-course-2026",
        "python -m tokenizer=bert",
        "echo 'max_tokens: 400, prompt_tokens: 12'",
        "git commit --author='Alice <alice@example.com>' -m 'fix'",
        "ssh-keygen -t ed25519 -C alice@example.com",
        "cat ~/.ssh/id_ed25519.pub | pbcopy",
        "AKIAIOSFODNN7 is too short to be a key",
        "kill -9 $(lsof -t -iTCP:3000 -sTCP:LISTEN)",
        "say build done",
        // A name followed by a space and a file name or path is not a secret (review of item 11).
        "grep password: config.yml",
        "grep -rn token= src/",
        "sed -n '/token=/p' app.log",
        "grep -rn 'api_key =' .",
        "curl -b cookies.txt https://x.example.com",
        "what is a cookie: explain",
        "echo hello | sudo tee /etc/hosts.new",
        "htpasswd -c .htpasswd admin",
    ]

    @Test(arguments: positives)
    func redactsSecrets(input: String, expected: String) {
        #expect(SecretRedaction.redact(input) == expected)
    }

    @Test(arguments: negatives)
    func leavesOrdinaryTextAlone(input: String) {
        #expect(SecretRedaction.redact(input) == input)
        #expect(SecretRedaction.kinds(in: input).isEmpty)
    }

    @Test func redactingTwiceChangesNothingMore() {
        for (input, _) in Self.positives {
            let once = SecretRedaction.redact(input)
            #expect(SecretRedaction.redact(once) == once, "\(input)")
        }
    }

    @Test func reportsKindsInRuleOrder() {
        let text = "OPENAI_API_KEY=\(S.openAIKey) DB_PASSWORD=x curl https://a:b@h.example.com"
        #expect(SecretRedaction.kinds(in: text) == ["openai-key", "url-password", "secret"])
        #expect(SecretRedaction.placeholder("jwt") == "<redacted-jwt>")
    }

    /// The bundled library is ordinary text: no recipe holds a real secret.
    @Test func recipeLibraryIsUnchanged() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/WindfallRecall/Recipes").standardized
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }
        var count = 0
        for file in files {
            let recipes = try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: folder.appending(path: file)))
            for recipe in recipes {
                count += 1
                #expect(SecretRedaction.redact(recipe.request) == recipe.request)
                #expect(SecretRedaction.redact(recipe.command) == recipe.command)
            }
        }
        #expect(count > 400)
    }

    /// Nor does any dev request or retrieved example of the baseline run.
    @Test func evalGoldenIsUnchanged() {
        for (_, c) in BaselinePromptGoldenTests.evalGolden.cases {
            #expect(SecretRedaction.redact(c.request) == c.request)
            for pair in c.examples { #expect(SecretRedaction.redact(pair[1]) == pair[1]) }
        }
    }
}
