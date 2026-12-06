const assert = require('node:assert/strict');
const { test } = require('node:test');
const updateIOSAppSizeComment = require('../ios-app-size-comment.js');

const repository = { full_name: 'duckduckgo/apple-browsers' };
const bot = { login: 'github-actions[bot]' };

function fixture({ comments = [], pull = {}, failWrite = false } = {}) {
    const writes = [];
    const warnings = [];
    const write = method => async params => {
        if (failWrite) throw new Error('Comments unavailable');
        writes.push({ method, ...params });
    };
    const listComments = async () => {};
    return {
        writes,
        warnings,
        options: {
            github: {
                paginate: async (method, params) => {
                    assert.equal(method, listComments);
                    assert.equal(params.issue_number, 42);
                    return comments;
                },
                rest: {
                    issues: { listComments, createComment: write('create'), updateComment: write('update') },
                    pulls: {
                        get: async ({ pull_number }) => {
                            assert.equal(pull_number, 42);
                            return {
                                data: {
                                    state: 'open',
                                    base: { ref: 'main', repo: repository },
                                    head: { sha: 'head-sha', repo: repository },
                                    ...pull,
                                },
                            };
                        },
                    },
                },
            },
            context: {
                eventName: 'pull_request',
                payload: { pull_request: { number: 42 } },
                repo: { owner: 'duckduckgo', repo: 'apple-browsers' },
                runNumber: 10,
                runAttempt: 1,
                runId: 100,
                serverUrl: 'https://github.com',
            },
            core: { warning: message => warnings.push(message) },
            expectedBase: 'main',
            expectedHead: 'head-sha',
            warning: true,
            body: 'App bundle grew by 1,024 KB.',
        },
    };
}

function warningComment({ run = 9, attempt = 1, user = bot, body = 'Previous report' } = {}) {
    return { id: 1, user, body: `<!-- ios-app-size-warning run=${run} attempt=${attempt} -->\n${body}` };
}

test('creates a single identified warning with the report and build link', async () => {
    const { options, writes } = fixture({ comments: [warningComment({ user: { login: 'other[bot]' } })] });
    await updateIOSAppSizeComment(options);
    assert.equal(writes.length, 1);
    assert.equal(writes[0].method, 'create');
    assert.match(writes[0].body, /^<!-- ios-app-size-warning run=10 attempt=1 -->/);
    assert.match(writes[0].body, /App bundle grew by 1,024 KB/);
    assert.match(writes[0].body, /\/actions\/runs\/100/);
});

test('updates a warning and marks it resolved once the comparison falls below the threshold', async () => {
    const { options, writes } = fixture({ comments: [warningComment()] });
    await updateIOSAppSizeComment(options);
    await updateIOSAppSizeComment({ ...options, warning: false, body: 'App bundle grew by 2 KB.' });
    assert.deepEqual(writes.map(({ method, comment_id }) => [method, comment_id]), [['update', 1], ['update', 1]]);
    assert.match(writes[1].body, /warning resolved/);
    assert.match(writes[1].body, /2 KB/);
});

test('does not create a comment below the threshold or rewrite an identical rerun', async () => {
    const comments = [];
    const { options, writes } = fixture({ comments });
    await updateIOSAppSizeComment({ ...options, warning: false });
    assert.equal(writes.length, 0);
    await updateIOSAppSizeComment(options);
    comments.push({ id: 1, user: bot, body: writes[0].body });
    await updateIOSAppSizeComment({ ...options, context: { ...options.context, runAttempt: 2 } });
    assert.equal(writes.length, 1);
});

test('keeps a newer workflow run or attempt from being replaced', async () => {
    for (const comment of [warningComment({ run: 11 }), warningComment({ run: 10, attempt: 2 })]) {
        const { options, writes } = fixture({ comments: [comment] });
        await updateIOSAppSizeComment(options);
        assert.equal(writes.length, 0);
    }
});

test('skips an outdated head, a closed PR, an unexpected base, and a fork', async () => {
    const stalePRs = [
        { head: { sha: 'new-head', repo: repository } },
        { state: 'closed' },
        { base: { ref: 'release', repo: repository } },
        { head: { sha: 'head-sha', repo: { full_name: 'contributor/apple-browsers' } } },
    ];
    for (const pull of stalePRs) {
        const { options, writes } = fixture({ pull });
        await updateIOSAppSizeComment(options);
        assert.equal(writes.length, 0);
    }
});

test('can validate a comparison against the configured preview base', async () => {
    const { options, writes } = fixture({
        pull: { base: { ref: 'sam/ios-app-size', repo: repository } },
    });
    await updateIOSAppSizeComment({ ...options, expectedBase: 'sam/ios-app-size' });
    assert.equal(writes.length, 1);
});

test('reports a GitHub API failure without failing the job', async () => {
    const { options, writes, warnings } = fixture({ failWrite: true });
    await updateIOSAppSizeComment(options);
    assert.equal(writes.length, 0);
    assert.deepEqual(warnings, ['Could not update the iOS size comment on PR #42: Comments unavailable']);
});
