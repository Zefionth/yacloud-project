// Генерирует backend.hcl из secrets/tfstate.key.txt (вывод bootstrap/00-service-accounts.sh).
// Запуск: node scripts/make-backend-hcl.js
const fs = require("fs");
const path = require("path");

const root = path.resolve(__dirname, "..");
const keyFile = path.join(root, "secrets", "tfstate.key.txt");
const outFile = path.join(root, "backend.hcl");

if (!fs.existsSync(keyFile)) {
  console.error(`Нет ${keyFile}. Запусти bootstrap/00-service-accounts.sh`);
  process.exit(1);
}

const text = fs.readFileSync(keyFile, "utf8");
const accessKey = text.match(/key_id:\s*(\S+)/)?.[1];
const secretKey = text.match(/^secret:\s*(\S+)/m)?.[1];

if (!accessKey || !secretKey) {
  console.error("Не удалось разобрать ключ статического доступа");
  process.exit(1);
}

fs.writeFileSync(
  outFile,
  [
    `access_key = "${accessKey}"`,
    `secret_key = "${secretKey}"`,
    "",
  ].join("\n"),
);
console.log(`backend.hcl обновлён (${accessKey})`);
