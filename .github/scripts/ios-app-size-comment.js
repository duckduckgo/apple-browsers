const markerPattern = /^<!-- ios-app-size-warning run=(\d+) attempt=(\d+) -->\n/;
const botLogin = 'github-actions[bot]';

module.exports = async function updateIOSAppSizeComment({
    github, context, core, expectedBase, expectedHead, warning, body,
}) {
    const issueNumber = context.payload.pull_request?.number;
    const { runNumber, runAttempt } = context;
    if (context.eventName !== 'pull_request' || !issueNumber || !expectedBase || !expectedHead ||
        typeof warning !== 'boolean' || !body || !Number.isSafeInteger(runNumber) ||
        !Number.isSafeInteger(runAttempt)) {
        return;
    }

    const repo = context.repo;
    try {
        const comments = await github.paginate(github.rest.issues.listComments, {
            ...repo,
            issue_number: issueNumber,
            per_page: 100,
        });
        const existing = comments.find(comment =>
            comment.user?.login === botLogin && markerPattern.test(comment.body ?? ''));
        if (!existing && !warning) return;

        const title = warning ? 'iOS Release app size warning' : 'iOS Release app size warning resolved';
        const runURL = `${context.serverUrl}/${repo.owner}/${repo.repo}/actions/runs/${context.runId}`;
        const contents = `### ${title}\n\n${body.trim()}\n\n[Build details](${runURL})`;
        if (existing) {
            const [marker, previousRun, previousAttempt] = existing.body.match(markerPattern);
            if (Number(previousRun) > runNumber ||
                (Number(previousRun) === runNumber && Number(previousAttempt) > runAttempt) ||
                existing.body.slice(marker.length) === contents) {
                return;
            }
        }

        const { data: pull } = await github.rest.pulls.get({ ...repo, pull_number: issueNumber });
        const fullName = `${repo.owner}/${repo.repo}`.toLowerCase();
        if (pull.state !== 'open' || pull.base.ref !== expectedBase || pull.head.sha !== expectedHead ||
            pull.head.repo?.full_name.toLowerCase() !== fullName ||
            pull.base.repo?.full_name.toLowerCase() !== fullName) {
            return;
        }

        const commentBody = `<!-- ios-app-size-warning run=${runNumber} attempt=${runAttempt} -->\n${contents}`;
        if (existing) {
            await github.rest.issues.updateComment({ ...repo, comment_id: existing.id, body: commentBody });
        } else {
            await github.rest.issues.createComment({ ...repo, issue_number: issueNumber, body: commentBody });
        }
    } catch (error) {
        core.warning(`Could not update the iOS size comment on PR #${issueNumber}: ${error.message}`);
    }
};
