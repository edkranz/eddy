import type {
  OAuthProviderOptions, ResolveExternalTokenInput, ResolveExternalTokenResult,
} from '@cloudflare/workers-oauth-provider';
import { authenticateApiKey } from '../apikeys/service';
import type { Env } from '../env';
import type { EddyAuthProps } from '../mcp/context';

export const OAUTH_AUTHORIZE_PATH = '/oauth/authorize';
export const OAUTH_TOKEN_PATH = '/oauth/token';
export const OAUTH_REGISTER_PATH = '/oauth/register';

export function mcpResource(baseUrl: string): string {
  return `${baseUrl.replace(/\/+$/, '')}/mcp`;
}

/** Lets Claude Code send `Authorization: Bearer eddy_…`. Runs only when the token is not one this provider issued. */
export async function resolveApiKeyToken({ token, env }: ResolveExternalTokenInput<Env>): Promise<ResolveExternalTokenResult | null> {
  const auth = await authenticateApiKey(env.DB, token);
  if (!auth) return null;
  const props: EddyAuthProps = { userId: auth.userId, via: 'api_key' };
  return { props, audience: mcpResource(env.PUBLIC_BASE_URL) };
}

export function buildOAuthOptions(
  baseUrl: string,
  handlers: { api: NonNullable<OAuthProviderOptions<Env>['apiHandler']>; default: OAuthProviderOptions<Env>['defaultHandler'] },
): OAuthProviderOptions<Env> {
  return {
    apiRoute: '/mcp',
    apiHandler: handlers.api,
    defaultHandler: handlers.default,
    authorizeEndpoint: OAUTH_AUTHORIZE_PATH,
    tokenEndpoint: OAUTH_TOKEN_PATH,
    clientRegistrationEndpoint: OAUTH_REGISTER_PATH,
    resourceMetadata: { resource: mcpResource(baseUrl), resource_name: 'Eddy' },
    clientIdMetadataDocumentEnabled: true,
    accessTokenTTL: 3600,
    refreshTokenTTL: 90 * 24 * 3600,
    resolveExternalToken: resolveApiKeyToken,
  };
}
