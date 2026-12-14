# Keycloak pour SUQ

Serveur d'identité commun à tous les serveurs SUQ (Qatar d'abord, puis les autres régions)
et, plus tard, à Matrix Synapse. Un seul compte SUQ sert partout.

- Connexion : nom d'utilisateur **ou** e-mail + mot de passe.
- Inscription : nom d'utilisateur, mot de passe, e-mail et numéro de mobile (format international, ex. `+97455551234`).
- Thème de connexion `suq` (logo vague, orange Rivage `#ff4500`), en arabe, anglais et français.

## Contenu du dossier

| Fichier                | Rôle                                                                           |
| ---------------------- | ------------------------------------------------------------------------------ |
| `Dockerfile`           | Image Keycloak 26.8.2 avec le thème SUQ, compilée pour PostgreSQL              |
| `railway.json`         | Réglages du service Railway (build Docker, healthcheck `/realms/suq`)          |
| `realm/suq-realm.json` | Realm `suq` importé **au premier démarrage seulement** (jamais écrasé ensuite) |
| `themes/suq/login/`    | Thème des pages de connexion et d'inscription                                  |

### Règles du realm `suq`

- Nom d'utilisateur : 3 à 30 caractères, lettres latines, chiffres et `_` (mêmes règles que Mastodon),
  enregistré en minuscules, non modifiable ensuite.
- E-mail obligatoire et unique, vérifié par e-mail (`SUQ_VERIFY_EMAIL=false` pour désactiver).
- Mobile obligatoire, attribut `phoneNumber`, renvoyé dans le claim OIDC `phone_number` (scope `phone`).
  Le numéro n'est pas encore vérifié par SMS : il faudra une extension Keycloak et un fournisseur SMS.
- Mot de passe : 8 caractères minimum, différent du nom d'utilisateur et de l'e-mail.
- Inscription par le flux `suq registration` : le mot de passe est saisi sur le formulaire d'inscription,
  même quand la vérification d'e-mail est active (sinon Keycloak 26 le demande après la vérification).
- Protection contre la force brute activée.

## Déploiement sur Railway

Le déploiement passe par GitHub : on fusionne sur `main`, Railway reconstruit le service.

1. Créer un service depuis le dépôt `souq_server`, **Root Directory** = `/engines/souq/keycloak`
   (Railway lit `railway.json` dans ce dossier).
2. Base de données : soit une base `keycloak` dans le PostgreSQL existant, soit un PostgreSQL dédié.
3. Variables du service :

```
KC_DB_URL=jdbc:postgresql://<hôte>:<port>/keycloak
KC_DB_USERNAME=...
KC_DB_PASSWORD=...
KC_HOSTNAME=https://auth.suq.onl
KC_BOOTSTRAP_ADMIN_USERNAME=...        # compte admin temporaire, à remplacer après le 1er démarrage
KC_BOOTSTRAP_ADMIN_PASSWORD=...
SUQ_QA_CLIENT_SECRET=<secret long et aléatoire>
SUQ_QA_BACKEND_URL=https://souq-web-production-e8ba.up.railway.app
SUQ_QA_FRONTEND_URL=https://suq.onl
SUQ_SMTP_HOST=...                      # mêmes réglages SMTP que Mastodon
SUQ_SMTP_PORT=587
SUQ_SMTP_FROM=no-reply@suq.onl
SUQ_SMTP_USER=...
SUQ_SMTP_PASSWORD=...
```

4. Domaine : `auth.suq.onl` en domaine personnalisé du service (port 8080).

Les variables `SUQ_*` ne servent qu'au premier import. Ensuite, on change les réglages dans
la console d'administration (`https://auth.suq.onl/admin`) ; modifier `suq-realm.json` n'a plus d'effet
sur un realm déjà créé.

## Brancher Mastodon (souq-web et souq-sidekiq)

```
OIDC_ENABLED=true
OIDC_DISPLAY_NAME=SUQ
OIDC_ISSUER=https://auth.suq.onl/realms/suq
OIDC_DISCOVERY=true
OIDC_SCOPE=openid,profile,email,phone
OIDC_UID_FIELD=preferred_username
OIDC_CLIENT_ID=suq-qa
OIDC_CLIENT_SECRET=<même valeur que SUQ_QA_CLIENT_SECRET>
OIDC_REDIRECT_URI=https://souq-web-production-e8ba.up.railway.app/auth/auth/openid_connect/callback
OIDC_USE_PKCE=true
```

Le client `suq-qa` impose PKCE (S256), d'où `OIDC_USE_PKCE=true`.

Avec ces seules variables, la page de connexion Mastodon garde le formulaire actuel et ajoute un bouton
« SUQ ». Pour que Keycloak devienne la seule connexion, ajouter ensuite `OMNIAUTH_ONLY=true`
(et, pour relier les comptes existants par e-mail vérifié, `ALLOW_UNSAFE_AUTH_PROVIDER_REATTACH=true`).
Ces deux réglages changent la connexion des comptes existants : à décider avant de les activer.

Le front SUQ (Elk) n'a rien à changer : il passe déjà par `/oauth/authorize` de Mastodon,
qui renvoie vers Keycloak.

## Autres serveurs régionaux

Chaque serveur régional a son propre client dans le realm `suq` (ex. `suq-ae`, `suq-sa`),
avec son URL de retour. Les identifiants Keycloak sont partagés ; chaque serveur Mastodon crée
son compte local à la première connexion (`ben@qa…`, `ben@ae…`).

## Matrix Synapse (plus tard)

Ajouter un client `suq-matrix` dans le realm, puis dans `homeserver.yaml` :

```yaml
oidc_providers:
  - idp_id: suq
    idp_name: SUQ
    issuer: 'https://auth.suq.onl/realms/suq'
    client_id: 'suq-matrix'
    client_secret: '...'
    scopes: ['openid', 'profile', 'email']
    user_mapping_provider:
      config:
        localpart_template: '{{ user.preferred_username }}'
        display_name_template: '{{ user.preferred_username }}'
        email_template: '{{ user.email }}'
```

(ou Matrix Authentication Service avec Keycloak comme fournisseur amont).

## Tester en local

```bash
# depuis une distribution Keycloak 26.8.2 décompressée
cp -r engines/souq/keycloak/themes/suq <kc>/themes/
mkdir -p <kc>/data/import && cp engines/souq/keycloak/realm/suq-realm.json <kc>/data/import/
SUQ_QA_CLIENT_SECRET=dev SUQ_QA_BACKEND_URL=http://localhost:3000 \
SUQ_SMTP_HOST=localhost SUQ_SMTP_FROM=no-reply@suq.onl SUQ_VERIFY_EMAIL=false \
KC_BOOTSTRAP_ADMIN_USERNAME=admin KC_BOOTSTRAP_ADMIN_PASSWORD=admin \
<kc>/bin/kc.sh start-dev --import-realm
```
