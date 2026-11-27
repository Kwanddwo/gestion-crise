# MicroRide : compte rendu de projet

**Service de VTC simulé : architecture, déploiement et tests**

Projet de gestion de crise (blue team) · Maquette Ludus sur Proxmox · Novembre 2026

---

## Sommaire

1. [Synthèse](#1-synthèse)
2. [Contexte et objectifs](#2-contexte-et-objectifs)
3. [Architecture de l'infrastructure](#3-architecture-de-linfrastructure)
4. [Architecture logicielle](#4-architecture-logicielle)
5. [Déroulement d'une course](#5-déroulement-dune-course)
6. [Démonstration](#6-démonstration)
7. [Déploiement](#7-déploiement)
8. [Tests et validation](#8-tests-et-validation)
9. [Analyse de sécurité](#9-analyse-de-sécurité)

## 1. Synthèse

Le projet met en place la cible d'un exercice de gestion de crise : une entreprise fictive de transport avec chauffeur, comparable à Uber, basée sur l'application publique [MicroRide](https://github.com/Stonetech66/MicroRide).

| Élément | Réalisation |
|---|---|
| Application | 7 microservices Python, API HTTP et bus d'événements RabbitMQ |
| Infrastructure | 4 VM Debian 12 sur 4 VLAN, décrites avec Ludus et Ansible |
| Démonstration | Page web créée pour le projet : passager et chauffeur côte à côte |
| Tests applicatifs (local) | 19 contrôles réussis sur 19, course avec paiement réussie |
| Tests de filtrage (Proxmox) | 11 résultats sur 11 conformes à la politique réseau |

## 2. Contexte et objectifs

L'exercice simule une attaque contre les services d'une plateforme de VTC. La blue team doit disposer d'un système **réaliste**, **isolé** et **reconstructible**, où un incident a des effets visibles : courses bloquées, paiements frauduleux, données exposées.

MicroRide a été retenu pour les raisons suivantes :

- métier proche d'Uber (passagers, chauffeurs, courses, géolocalisation, paiement) ;
- service de paiement autonome avec sa propre base, placé sur une VM de facturation ;
- plusieurs bases, un bus de messages et des flux réseau variés à surveiller ;
- paiements simulés, donc aucun risque financier.

> **Licence :** le dépôt d'origine ne contient pas de fichier de licence. Ce point est à valider avec l'encadrement avant toute redistribution.

## 3. Architecture de l'infrastructure

```mermaid
flowchart LR
    client["client (VLAN 50)<br/>XFCE + Firefox"]
    kali["Kali (VLAN 99)<br/>attaquant"]
    backend["backend (VLAN 10)<br/>nginx, microservices<br/>RabbitMQ, Redis"]
    billing["billing (VLAN 20)<br/>API de paiement + consommateur"]
    db[("database (VLAN 30)<br/>PostgreSQL 15, MongoDB 6")]

    client -->|80| backend
    kali -->|80| backend
    backend -->|8000| billing
    billing -->|5672| backend
    backend -->|"5432, 27017"| db
    billing -->|5432| db
```

| VM | VLAN / adresse | vCPU | RAM | Fonction |
|---|---|---|---|---|
| microride-db | 30 / `10.X.30.10` | 2 | 4 Go | PostgreSQL et MongoDB |
| microride-backend | 10 / `10.X.10.10` | 4 | 6 Go | Passerelle, microservices, RabbitMQ, Redis |
| microride-billing | 20 / `10.X.20.10` | 2 | 2 Go | API de paiement et consommateur |
| client | 50 / `10.X.50.10` | 2 | 4 Go | Poste de démonstration |

`X` désigne le numéro du range. Total : 10 vCPU et 16 Go de RAM, hors routeur Ludus et Kali (optionnelle dans la configuration).

**Politique réseau :** entre VLAN, tout flux non déclaré est refusé (`REJECT`). Seuls les flux du schéma sont autorisés. La sortie vers Internet reste ouverte pour l'installation des paquets, le téléchargement des images et le fond de carte.

## 4. Architecture logicielle

| Service | Responsabilité | Stockage |
|---|---|---|
| user-account | Inscription, connexion, jetons JWT | PostgreSQL |
| ride | Demande, confirmation, annulation, historique | PostgreSQL, Redis |
| driver | Profil, disponibilité, acceptation ou refus | PostgreSQL, Redis |
| tracking | Positions GPS, chauffeur le plus proche, temps d'arrivée | MongoDB |
| notification | Événements en direct (WebSocket) | MongoDB, Redis |
| analysis | Calcul du tarif (aléatoire) | Aucun |
| payment | Enregistrement simulé des paiements | PostgreSQL |

- **Technologies :** Python 3.9, FastAPI, SQLAlchemy, Motor, nginx 1.27, RabbitMQ 3.13, Redis 7, Docker Compose.
- **Communication :** HTTP pour les actions de l'utilisateur, RabbitMQ (échanges de type *topic*) pour les événements.
- **Passerelle :** nginx est le point d'entrée des clients et relaie `/payment-service` vers la VM billing.
- **Données :** une base PostgreSQL et un compte par service. Certaines données sont dupliquées, la cohérence est donc à terme.

## 5. Déroulement d'une course

1. Le passager demande une course.
2. `analysis` calcule le tarif.
3. Le passager confirme le tarif.
4. `tracking` cherche le chauffeur disponible le plus proche (rayon de 10 km, position de moins de 30 s).
5. Le chauffeur accepte la demande.
6. Les étapes se succèdent : arrivée, départ, fin de course.
7. Le passager paie.
8. Le passager et le chauffeur sont notifiés.

Le temps d'arrivée est une approximation (distance à vol d'oiseau et vitesse estimée), sans prise en compte des routes ni du trafic.

## 6. Démonstration

MicroRide ne fournit pas d'interface. La page de démonstration appelle la véritable API et affiche les messages reçus par WebSocket. Seul le déplacement de la voiture est simulé.

**Accès :** ouvrir la console noVNC de la VM client ; Firefox affiche `http://10.X.10.10/demo/`.

**Scénario :** `Create demo rider + driver` → `Request ride` → `Confirm fare` → `Accept` → `Arrived at pickup` → `Start trip` → `Complete trip` → `Pay`.

## 7. Déploiement

Le code se trouve dans le dossier `ludus/` (branche `ludus-lab`) :

| Élément | Rôle |
|---|---|
| `range-config.yml` | VM, VLAN, ressources, ordre de déploiement, pare-feu |
| `roles/ludus_microride` | Rôle des VM database, backend et billing |
| `roles/ludus_xfce_client` | Bureau XFCE et Firefox |
| `scripts/smoke-test.sh` | 19 contrôles de bout en bout |

```bash
cd /root/microride && git pull && cd ludus
export LUDUS_API_KEY=$(cat /root/.microride-ludus-key)
L="ludus --url https://127.0.0.1:8080"
$L ansible role add -d ./roles/ludus_microride --force
$L ansible role add -d ./roles/ludus_xfce_client --force
$L range config get          # sauvegarder la configuration actuelle
$L range config set -f range-config.yml   # remplace toute la configuration
$L range deploy
$L range logs -f
```

**Adaptations apportées à MicroRide :**

| Constat | Correction |
|---|---|
| Déploiement d'origine sur Kubernetes et Helm | Docker Compose sur chaque VM |
| Bases et caches multipliés par service | PostgreSQL, MongoDB et Redis partagés, séparation logique |
| Images Alpine, risque d'échec de compilation | Image `python:3.9-slim` |
| Paiement : `driver_id` lu sans être sélectionné | Colonne ajoutée à la requête |
| Notification : clés d'événements de paiement différentes | Clés alignées sur `payment.ride.*` |
| PyMongo non figé, incompatible avec Motor 3.1.2 | PyMongo fixé à 4.3.3 |

## 8. Tests et validation

### 8.1 Tests applicatifs

| Test | Environnement | Résultat |
|---|---|---|
| Conformité au schéma Ludus | Schéma officiel | Aucune erreur |
| Construction des 7 images | Docker local | Réussie |
| Démarrage depuis des bases vides | 17 conteneurs, Docker local | Tous démarrés |
| Smoke test | Docker local | 19 sur 19 |
| Course complète avec paiement | Chrome automatisé | Réussie |
| Rôle du poste client | VM Debian 12 sous QEMU | Page ouverte dans Firefox |

Le parcours d'échec de paiement n'a pas été exécuté.

### 8.2 Tests de filtrage sur Proxmox

Les tests ouvrent une connexion TCP depuis une VM avec `qm guest exec` (agent invité) et `/dev/tcp`.

| Source (VM) | Destination | Port | Attendu | Observé | Code de sortie |
|---|---|---|---|---|---|
| backend (110) | database | 5432 | Autorisé | Connexion réussie | 0 |
| backend (110) | database | 27017 | Autorisé | Connexion réussie | 0 |
| backend (110) | billing | 8000 | Autorisé | Connexion réussie | 0 |
| billing (111) | database | 5432 | Autorisé | Connexion réussie | 0 |
| billing (111) | backend | 5672 | Autorisé | Connexion réussie | 0 |
| client (103) | backend | 80 | Autorisé | Connexion réussie | 0 |
| Kali (104) | backend | 80 | Autorisé | Connexion réussie | 0 |
| client (103) | database | 5432 | Refusé | Connexion refusée | 1 |
| client (103) | billing | 8000 | Refusé | Connexion refusée | 1 |
| billing (111) | database | 27017 | Refusé | Connexion refusée | 1 |
| Kali (104) | backend | 5672 | Refusé | Connexion refusée | 1 |

**Bilan :** les 7 flux autorisés fonctionnent et les 4 flux interdits testés sont refusés. Les interdictions sont vérifiées par échantillon, pas de manière exhaustive.

<details>
<summary>Commandes utilisées</summary>

```bash
# Flux autorisés (exitcode = 0)
qm guest exec 110 -- timeout 3 bash -c 'echo > /dev/tcp/10.1.30.10/5432'
qm guest exec 110 -- timeout 3 bash -c 'true > /dev/tcp/10.1.30.10/27017'
qm guest exec 110 -- timeout 3 bash -c 'true > /dev/tcp/10.1.20.10/8000'
qm guest exec 111 -- timeout 3 bash -c 'true > /dev/tcp/10.1.30.10/5432'
qm guest exec 111 -- timeout 3 bash -c 'true > /dev/tcp/10.1.10.10/5672'
qm guest exec 103 -- timeout 3 bash -c 'true > /dev/tcp/10.1.10.10/80'
qm guest exec 104 -- timeout 3 bash -c 'true > /dev/tcp/10.1.10.10/80'

# Flux interdits (Connection refused, exitcode = 1)
qm guest exec 103 -- timeout 3 bash -c 'echo > /dev/tcp/10.1.30.10/5432'
qm guest exec 103 -- timeout 3 bash -c 'true > /dev/tcp/10.1.20.10/8000'
qm guest exec 111 -- timeout 3 bash -c 'true > /dev/tcp/10.1.30.10/27017'
qm guest exec 104 -- timeout 3 bash -c 'true > /dev/tcp/10.1.10.10/5672'
```

</details>

### 8.3 Reste à valider

- Le déploiement Ludus complet, de bout en bout.
- L'installation de Docker par le rôle sur les VM Ludus (non couverte par le test local).

**Conflit d'adresses connu :** la maquette précédente (MiniArchi) utilise aussi `10.1.10.10` et `10.1.30.10`. Les deux ne peuvent pas fonctionner ensemble sans changer ces adresses. L'état de PostgreSQL sur la VM `db01` est à vérifier si elle est conservée.

## 9. Analyse de sécurité

Ces faiblesses viennent du code d'origine ou de choix de maquette. Elles sont utiles à l'exercice, mais inacceptables en production.

| Faiblesse | Conséquence possible | Correction attendue |
|---|---|---|
| API de paiement sans authentification | Course d'autrui déclarée payée | Jeton et contrôle du propriétaire |
| Position GPS sans authentification | Affectation des chauffeurs perturbée | Jeton lié au chauffeur |
| Profil chauffeur lisible sans jeton | Collecte d'informations | Contrôle d'accès |
| Secret JWT unique et faible | Jetons falsifiés | Secret fort ou signature asymétrique |
| Déconnexion sans révocation | Jeton volé réutilisable | Liste de révocation |
| HTTP, jeton WebSocket dans l'URL | Interception, jetons dans les journaux | TLS, masquage |
| CORS ouvert, Swagger public, pas de limite de débit | Reconnaissance, force brute | Restriction et limitation |
| Comptes MongoDB et RabbitMQ privilégiés ou partagés | Compromission étendue | Comptes dédiés limités |
| Dépendances de 2022-2023 | Vulnérabilités possibles (non auditées) | Analyse et mise à jour |
| Secrets de maquette dans un dépôt public | Accès pour tout lecteur | Dépôt privé, rotation, coffre-fort |

**Points de collecte :** journaux nginx, PostgreSQL et conteneurs (`docker compose logs` dans `/opt/microride`), interface RabbitMQ (port 15672). Aucun SIEM n'est encore en place.

**Scénarios envisagés :**

| Incident | Indices | Réponse attendue |
|---|---|---|
| Fraude au paiement | Paiements sans parcours de course | Bloquer la route, rapprocher les données |
| Chauffeurs fantômes | Positions incohérentes | Filtrer, invalider, informer |
| Prise de comptes | Série de réponses 401 sur `/login` | Limiter le débit, réinitialiser les accès |
| Panne de messagerie | Files qui grossissent | Rétablir RabbitMQ, vérifier la cohérence |
| Fuite de données | Connexions inhabituelles aux bases | Isoler, changer les secrets, évaluer la notification CNIL |


## Conclusion

La maquette fournit une plateforme de VTC fonctionnelle en test local, segmentée et décrite par du code. Les tests sur Proxmox confirment le filtrage sur les flux vérifiés. La validation du déploiement complet reste à réaliser.

## Références

- [Application MicroRide](https://github.com/Stonetech66/MicroRide)
- [Ludus : configuration](https://docs.ludus.cloud/docs/configuration)
- [Ludus : rôles](https://docs.ludus.cloud/docs/using-ludus/roles)
- [Code du projet](https://github.com/Kwanddwo/gestion-crise/tree/ludus-lab)
