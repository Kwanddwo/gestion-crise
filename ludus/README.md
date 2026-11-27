# MicroRide : maquette de VTC pour un exercice de gestion de crise

Ce dossier déploie, avec [Ludus](https://docs.ludus.cloud) sur Proxmox, une entreprise fictive de VTC (type Uber)
qui sert de cible à l'exercice de la blue team.

L'application est [MicroRide](https://github.com/Stonetech66/MicroRide) : des microservices Python (FastAPI) pour les
comptes, les courses, les chauffeurs, le suivi GPS, les notifications et le paiement (simulé).
Une page de démonstration permet de suivre une course complète dans le navigateur.

## Architecture

| VM | Adresse | Contenu |
|----|---------|---------|
| `backend` | `10.X.10.10` | Passerelle nginx (port 80), microservices, RabbitMQ, Redis |
| `billing` | `10.X.20.10` | Service de paiement |
| `database` | `10.X.30.10` | PostgreSQL et MongoDB |
| `client` | `10.X.50.10` | Bureau XFCE et Firefox, pour la démonstration |
| `kali` (désactivée) | `10.X.99.1` | Machine de l'attaquant |

`X` est le numéro du range Ludus. Chaque VM est sur son propre VLAN.

```
 client / kali ──80──▶ backend ──8000──▶ billing
                         │  ▲               │
                         │  └──── 5672 ─────┤
                   5432, 27017            5432
                         ▼                  ▼
                      ──────── database ────────
```

Entre VLAN, tout ce qui n'est pas sur ce schéma est bloqué par le routeur Ludus.

## Contenu du dossier

| Fichier | Rôle |
|---------|------|
| `range-config.yml` | Les VM, les VLAN et les règles du pare-feu |
| `roles/ludus_microride/` | Installe la base de données, le backend ou le paiement, selon la VM |
| `roles/ludus_xfce_client/` | Installe le poste client graphique |
| `scripts/smoke-test.sh` | Vérifie rapidement que l'application fonctionne |

## Déployer

Sur le nœud Proxmox, dans une copie de ce dépôt :

```bash
cd ludus
export LUDUS_API_KEY=...            # votre clé API Ludus
L="ludus --url https://127.0.0.1:8080"

$L ansible role add -d ./roles/ludus_microride --force
$L ansible role add -d ./roles/ludus_xfce_client --force
$L range config set -f range-config.yml   # remplace toute la configuration du range
$L range deploy
$L range logs -f                          # suivre l'avancement ; en cas d'échec : $L range errors
```

Le premier déploiement prend de 20 à 40 minutes. Les VM ont besoin d'Internet.

## Voir la démonstration

1. Dans Proxmox, ouvrir la **console noVNC** de la VM `client`.
2. La session s'ouvre seule et Firefox affiche `http://10.X.10.10/demo/`.
3. Suivre les boutons numérotés : créer les comptes, demander une course, l'accepter côté chauffeur,
   faire le trajet, puis payer.

## Pour aller plus loin

- **Réglages et mots de passe** : `roles/ludus_microride/defaults/main.yml`. Ce sont des valeurs de maquette :
  ne les réutilisez pas ailleurs.
- **Journaux** : sur chaque VM, `cd /opt/microride && docker compose logs <service>`.
- **Documentation des API** : `http://10.X.10.10/<service>/docs`.
- **Modifications du code d'origine** : version figée, puis quatre corrections appliquées automatiquement
  (voir `roles/ludus_microride/tasks/source.yml`).

> MicroRide est un dépôt public, mais il ne contient pas de licence.
> Les paiements sont simulés : aucune vraie transaction n'a lieu.
