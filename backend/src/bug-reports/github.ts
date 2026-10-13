import type { Env } from '../env';

/**
 * Creates GitHub issues for bug reports with a fine-grained personal access token (secret GITHUB_ISSUES_TOKEN, Issues:
 * read and write on GITHUB_ISSUES_REPO only). Nothing here logs or returns the token in an error.
 */

export const GITHUB_API = 'https://api.github.com';
/** GitHub refuses API requests without a User-Agent. */
export const GITHUB_USER_AGENT = 'eddy-backend';
const TIMEOUT_MS = 8_000;

export interface GitHubConfig { repo: string; token: string }

/** Null until GITHUB_ISSUES_REPO ("owner/name") and the GITHUB_ISSUES_TOKEN secret are both set: reports then queue. */
export function githubConfig(env: Env): GitHubConfig | null {
  const repo = env.GITHUB_ISSUES_REPO?.trim();
  const token = env.GITHUB_ISSUES_TOKEN?.trim();
  return repo && token && /^[\w.-]+\/[\w.-]+$/.test(repo) ? { repo, token } : null;
}

export type GitHubErrorCode =
  | 'unauthorized' // 401: the token is wrong, expired or revoked
  | 'forbidden' // 403 (not a rate limit): the token lacks Issues write on the repo
  | 'not_found' // 404: no such repo, or the token cannot see it
  | 'invalid' // 422: GitHub refused the issue itself
  | 'rate_limited' // 429, or a 403 rate limit
  | 'unavailable' // 5xx
  | 'network' // fetch failed or timed out
  | 'unexpected'; // any other status or a body we cannot read

export class GitHubError extends Error {
  constructor(readonly code: GitHubErrorCode, readonly status: number) {
    super(`github: ${code} (HTTP ${status})`);
    this.name = 'GitHubError';
  }

  /** The token or the repo is set up wrong: retrying soon will not help, but the owner fixing it will. */
  get isConfig(): boolean {
    return this.code === 'unauthorized' || this.code === 'forbidden' || this.code === 'not_found';
  }
}

export interface IssueInput { title: string; body: string; labels: string[] }
export interface CreatedIssue { number: number; url: string }

async function post(config: GitHubConfig, issue: IssueInput): Promise<Response> {
  try {
    return await fetch(`${GITHUB_API}/repos/${config.repo}/issues`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${config.token}`,
        Accept: 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': GITHUB_USER_AGENT,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(issue.labels.length > 0 ? issue : { title: issue.title, body: issue.body }),
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch {
    throw new GitHubError('network', 0);
  }
}

function failure(res: Response): GitHubError {
  switch (res.status) {
    case 401: return new GitHubError('unauthorized', 401);
    case 403: return new GitHubError(res.headers.get('x-ratelimit-remaining') === '0' || res.headers.has('retry-after') ? 'rate_limited' : 'forbidden', 403);
    case 404: return new GitHubError('not_found', 404);
    case 422: return new GitHubError('invalid', 422);
    case 429: return new GitHubError('rate_limited', 429);
    default: return new GitHubError(res.status >= 500 ? 'unavailable' : 'unexpected', res.status);
  }
}

/**
 * POST /repos/{repo}/issues. A label the repo does not have yet is created with the issue when the token may, and
 * otherwise GitHub answers 422: the issue is then created again without labels, once. GitHub takes no idempotency
 * key, so a post that times out after GitHub created the issue is posted again by the retry: a duplicate issue, never
 * a lost report.
 */
export async function createIssue(config: GitHubConfig, issue: IssueInput): Promise<CreatedIssue> {
  let res = await post(config, issue);
  if (res.status === 422 && issue.labels.length > 0) res = await post(config, { ...issue, labels: [] });
  if (!res.ok) throw failure(res);
  let body: { number?: unknown; html_url?: unknown };
  try {
    body = await res.json();
  } catch {
    throw new GitHubError('unexpected', res.status);
  }
  if (typeof body.number !== 'number' || typeof body.html_url !== 'string') throw new GitHubError('unexpected', res.status);
  return { number: body.number, url: body.html_url };
}
