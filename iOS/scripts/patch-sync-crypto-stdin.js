#!/usr/bin/env node

const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const sourceRoot = path.resolve(__dirname, '../sync_crypto');
const expectedCommit = 'c95bb934e3b7ec99efcd3e5e6fe1f9ca16c92738';
const actualCommit = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: sourceRoot, encoding: 'utf8' }).trim();
if (actualCommit !== expectedCommit) {
    throw new Error('Unexpected Sync fixture generator revision.');
}

function replaceExact(relativePath, before, after) {
    const filePath = path.join(sourceRoot, relativePath);
    const source = fs.readFileSync(filePath, 'utf8');
    if (source.split(before).length !== 2) {
        throw new Error(`Expected one patch target in ${relativePath}.`);
    }
    fs.writeFileSync(filePath, source.replace(before, after));
}

replaceExact('action/index.js', [
    "  const cmd = `./bin/gen_account_keys '${user_id}' '${password}' '${secretKey}'`;",
    '  console.log(`Executing \\`${cmd}\\`…`);',
    '',
    '  const output = JSON.parse(shell(cmd, { cwd: srcdir }));',
].join('\n'), [
    "  const cmd = './bin/gen_account_keys';",
    '  console.log(`Executing \\`${cmd}\\`…`);',
    '',
    '  const output = JSON.parse(shell(cmd, {',
    '    cwd: srcdir,',
    '    input: `${user_id}\\n${password}\\n${secretKey}\\n`',
    '  }));',
].join('\n'));

replaceExact('action/index.js', [
    "  const device_type = shell(`./bin/encrypt '${raw_device_type}' '${primary_key}'`, { cwd: srcdir });",
    "  const device_name = shell(`./bin/encrypt '${raw_device_name}' '${primary_key}'`, { cwd: srcdir });",
].join('\n'), [
    "  const device_type = shell('./bin/encrypt', {",
    '    cwd: srcdir,',
    '    input: `${raw_device_type}\\n${primary_key}\\n`',
    '  });',
    "  const device_name = shell('./bin/encrypt', {",
    '    cwd: srcdir,',
    '    input: `${raw_device_name}\\n${primary_key}\\n`',
    '  });',
].join('\n'));

replaceExact('cli/gen_account_keys.c', [
    'int main(int argc, char **argv) {',
    '    if (argc != 4) {',
    '        fprintf(stderr, "Usage: %s username password secret_key\\n", argv[0]);',
    '        fprintf(stderr, "  secret_key must be encoded in base64, with %d bytes.\\n", DDGSYNCCRYPTO_SECRET_KEY_SIZE);',
    '        return 1;',
    '    }',
].join('\n'), [
    'static bool read_input_line(char *buffer, size_t buffer_size)',
    '{',
    '    if (NULL == fgets(buffer, (int)buffer_size, stdin)) {',
    '        return false;',
    '    }',
    '    buffer[strcspn(buffer, "\\r\\n")] = \'\\0\';',
    '    return true;',
    '}',
    '',
    'int main(int argc, char **argv) {',
    '    char input_username[128];',
    '    char input_password[128];',
    '    char input_secret_key[128];',
    '    const char *username;',
    '    const char *password;',
    '    const char *b64_secret_key_input;',
    '',
    '    if (argc == 1) {',
    '        if (!read_input_line(input_username, sizeof(input_username)) ||',
    '            !read_input_line(input_password, sizeof(input_password)) ||',
    '            !read_input_line(input_secret_key, sizeof(input_secret_key))) {',
    '            fprintf(stderr, "Expected username, password and secret key on standard input.\\n");',
    '            return 1;',
    '        }',
    '        username = input_username;',
    '        password = input_password;',
    '        b64_secret_key_input = input_secret_key;',
    '    } else if (argc == 4) {',
    '        username = argv[1];',
    '        password = argv[2];',
    '        b64_secret_key_input = argv[3];',
    '    } else {',
    '        fprintf(stderr, "Usage: %s username password secret_key\\n", argv[0]);',
    '        fprintf(stderr, "  secret_key must be encoded in base64, with %d bytes.\\n", DDGSYNCCRYPTO_SECRET_KEY_SIZE);',
    '        return 1;',
    '    }',
].join('\n'));

replaceExact('cli/gen_account_keys.c', '    const char *b64_secret_key_input = argv[3];', '');
replaceExact('cli/gen_account_keys.c', [
    '    const char *username = argv[1];',
    '    const char *password = argv[2];',
].join('\n'), '');

replaceExact('cli/encrypt.c', [
    'int main(int argc, char **argv) {',
    '    if (argc != 3) {',
    '        fprintf(stderr, "Usage: %s msg_to_encrypt encryption_key\\n", argv[0]);',
    '        fprintf(stderr, "  encryption_key must be encoded in base64.\\n");',
    '        return 1;',
    '    }',
].join('\n'), [
    'static bool read_input_line(char *buffer, size_t buffer_size)',
    '{',
    '    if (NULL == fgets(buffer, (int)buffer_size, stdin)) {',
    '        return false;',
    '    }',
    '    buffer[strcspn(buffer, "\\r\\n")] = \'\\0\';',
    '    return true;',
    '}',
    '',
    'int main(int argc, char **argv) {',
    '    char input_message[4096];',
    '    char input_key[256];',
    '    const char *raw_msg;',
    '    const char *b64_key;',
    '',
    '    if (argc == 1) {',
    '        if (!read_input_line(input_message, sizeof(input_message)) ||',
    '            !read_input_line(input_key, sizeof(input_key))) {',
    '            fprintf(stderr, "Expected message and encryption key on standard input.\\n");',
    '            return 1;',
    '        }',
    '        raw_msg = input_message;',
    '        b64_key = input_key;',
    '    } else if (argc == 3) {',
    '        raw_msg = argv[1];',
    '        b64_key = argv[2];',
    '    } else {',
    '        fprintf(stderr, "Usage: %s msg_to_encrypt encryption_key\\n", argv[0]);',
    '        fprintf(stderr, "  encryption_key must be encoded in base64.\\n");',
    '        return 1;',
    '    }',
].join('\n'));

replaceExact('cli/encrypt.c', '    const char *b64_key = argv[2];', '');
replaceExact('cli/encrypt.c', '        const char *raw_msg = argv[1];', '');
