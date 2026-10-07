# PIC-SURE All-in-one

Welcome to PIC-SURE! The PIC-SURE all-in-one package is a comprehensive tool developed by the Avillach Lab that offers a
seamless and efficient installation process for the PIC-SURE ecosystem. This integrated package includes the PIC-SURE
API, a powerful and flexible programming interface that enables easy access to a wide variety of clinical and genomic
data sources. Additionally, the tool offers a customizable web-based user interface (UI) that enables users to explore
and analyze complex datasets visually and interactively. The All-in-one also includes a Jenkins server that facilitates
the developing, updating, testing, and deploying of PIC-SURE systems, making it easier for developers to manage and
monitor the PIC-SURE ecosystem.

## Table of Contents
- [What is PIC-SURE?](#what-is-pic-sure)
- [Using the All-in-one](#using-the-all-in-one)
  - [Assumptions](#assumptions)
  - [Pre-deployment Preparation](#pre-deployment-preparation)
  - [Minimum System Requirements](#minimum-system-requirements)
  - [Operating System Requirements](#operating-system-requirements)
  - [Data Loading Requirements](#data-loading-requirements)
- [Steps to Install on a Fresh Server](#steps-to-install-on-a-fresh-server)
- [Additional Information](#additional-information)
- [Data Loading](#data-loading)
  - [Uploading HPDS-ETL Configuration](#uploading-hpds-etl-configuration)
  - [Manual Load HPDS](#manual-load-hpds)
  - [Data Dictionary](docs/dictionary.md)
  - [Copy HPDS data from Dev to Prod](#copy-hpds-data-from-dev-to-prod)
- [Updating Jenkins](#updating-jenkins)
- [Users](#users)
  - [Adding and Removing Users](#adding-and-removing-users)
- [MacOS - Apple Chip - M1,M2,M3,etc](#macos---apple-chip---m1m2m3etc)
  - [Setup Docker](#setup-docker)
  - [Setup All in One](#setup-all-in-one)

## What is PIC-SURE?

The Patient-centered Information Commons: Standard Unification of Research Elements (PIC-SURE) platform integrates
different layers of clinical and genomic data from diverse data sources, providing a multifaceted approach to biomedical
research.
The PIC-SURE platform was built on i2b2 (Informatics for Integrating Biology & the Bedside, a data model created for EHR
data), with an Apache 2.0 license (open source). PIC-SURE has been deployed in both FISMA Moderate ATO and HI-TRUST
environments.

The PIC-SURE platform provides both an intuitive graphical user interface (UI) and an application programming
interface (API) to meet different use cases and levels of experience with data manipulation. The PIC-SURE UI allows for
an investigator to search for variables of interest and to conduct feasibility queries. In this way, cohorts are built
in real-time and results can be retrieved for analysis.

See more at [pic-sure.org](https://pic-sure.org/about)

## Using the All-in-one

### Assumptions:

- This system will be maintained by someone with either a basic understanding of Docker or the will to learn and develop
  that understanding over time.

- The server can access the internet and your browser can access the server on ports `80`, `443`, `8080`.

- You have `sudo` privileges or root account access on the server.

### Pre-deployment Preparation:

- Ensure that you have a Google or G-Suite account. You will create an initial admin user tied to a Google account.

- You need an Auth0 Client Secret(`AUTH0_CLIENT_SECRET`), Client ID(`AUTH0_CLIENT_ID`), and an `AUTH0_TENANT` value for
  the Configure Auth0 Integration Jenkins job. Please contact us at http://avillachlabsupport.hms.harvard.edu and
  select "PIC-SURE All-in-one evaluation client credentials" for evaluation Client Credentials. If you are just
  evaluating PIC-SURE in a demo environment with the demo data that is included, you should use our demo credentials.
  You will want to use production credentials for environments that have controlled access data. Please specify which of
  these use-cases applies in your request. The Auth0 Applicatioon created to obtain this `CLIENT_ID` and `CLIENT_SECRET`
  must have OpenID-Connect Compliance turned off in the Auth0 settings.

- Before you can safely run the system in production you will need a SSL certificate, chain, and key that is compatible
  with Apache HTTPD. We bootstrap the PIC-SURE application with a self-signed cert. You can use that to evaluate the
  software, but be sure to switch to a legitimate cert before loading real patient data or exposing your server to a
  wider audience.

### Minimum System Requirements:

- 32 GB of RAM (We actually have servers running on as little as 8G, but those see very light loads)
- 8 cores
- 100 GB of hard drive space plus enough to hold your data

### Operating System Requirements:

We run PIC-SURE on AlmaLinux 8.x internally, but we aim to support more operating systems than that. If you have a *nix
operating system with docker installed on it, we should be able to help you get PIC-SURE running. You might see some
breakages in the bash scripts that run the initial configurations, but once you get things correctly configured, docker
should provide enough environment normalization to keep you running.

### Data Loading Requirements:

The resources required to load the data are determined based on the attributes of the data (number of patients, metadata
per patient, annotations, etc.) and the mechanism to load the data (CSV, RDS). <br>
Examples:

- If you are loading the small example datasets provided, such as 1000 patients from CDC NHANES and/or one chromosome
  from 1000 Genomes, then the minimum system requirements (8 vCPU, 32 GB ram) will be excessive.
- Boston Children’s Hospital requires `m5.4xlarge` ec2 (16 vCPU, 64 GB ram) and `HEAPSIZE=40,960` to load the following:
    - Clinical data for 2.9 million patients, with 112,267 variables and 874,530,503 observed facts in total loaded from
      an RDBMS using SQLLoader. Using the CSV loader may result in more resources being needed.
    - Genomic data for 4,000 patients, with the following annotation columns configured using the HPDS annotation
      pipeline to generate those annotations for 30,879,078 total variants.
        - Allele frequency in GNOMAD
        - Variant_severity from VEP
        - Variant_consequence from VEP
    - After the data is loaded, running the UI only requires m5.large ec2 (2 vCPU and 8gb ram). This can range depending
      on the size of the data.
    - AWS cost estimates based on Boston Children’s Hospital: $1,600 - $1,700 monthly costs for hosting the application and data (depending on the size of the data). $2,000 - $3,000 quarterly costs to map, process, and stage the data (depending on the size of the data)
    - To increase the HEAPSIZE, visit vi /var/jenkins_home/jobs/Load\ HPDS\ Data\ From\ RDBMS/config.xml Go down to the bottom of the file and you will see a "docker run" command.  In that command, look for the HEAPSIZE parameter, which can be changed depending on the size of the data. 

- If the resources required to load your data exceed the minimum system requirements, you can spin up an additional VM
  dedicated to loading the data. After you are finished loading the data, then that VM can be shut off.
- Additionally if your dataset is sufficiently large that loading it would cause disruptions in query processing for
  your production environment, it is advised to use a separate environment to conduct loading.
- Since a precise calculation to determine the resources required for loading data takes a prohibitive effort, a trial
  and error approach is the most practical way to determine what the loading resource environment is for any set of
  data.
- After loading the data into a development environment, you can transfer the javabin files from the development
  environment to a production environment, but copying the following files: 1.) encryption_key 2.) columnMeta.javabin
  3.) allObservationsStore.javabin. Then run the “Start PIC-SURE” Jenkins job, which will stop and start the containers.

## Steps to install on a fresh server:

Note: If you are doing this on a Mac, __please read this section first__: [MacOS Steps](#macos---apple-chip---m1m2m3etc)

1. Install Docker. This process can vary widely depending on your OS of choice, so we're not going to attempt to give
you exact instructions. If you're following the legacy install instructions, you can skip this.

2. Install Git
`sudo yum -y install git` or `sudo apt install git`, etc. 

3. Clone the PIC-SURE All-in-one repository
`git clone https://github.com/hms-dbmi/pic-sure-all-in-one`

4. Install the dependencies and build the Jenkins container

`cd pic-sure-all-in-one/initial-configuration`
Choose one of the following use cases:
- *Fully dockerized install.* Our current happy path.
`./install-dependencies-docker.sh /path/to/desired/config/dir/`
- *Legacy install.* I know what I'm doing. `sudo ./install-dependencies.sh`
- *Jenkins on https.* This is rare:
```shell
sudo ./install-dependencies-docker.sh /path/to/desired/config/dir/
./convert-cert.sh path/to/cert.key path/to/cert.crt password-for-created-key
```

5. Browse to Jenkins server
   Point your browser at your server's IP on port `8080`.

  For example, if your server has IP `10.109.190.146`, please browse to http://10.109.190.146:8080

  Note: Work with your local IT department to ensure that this port is not available to the public internet, but is
  accessible to you on your intranet or VPN. Anyone with access to this port can launch any application they wish on your
  server.

  Once you have logged into Jenkins and have set up your admin account, you need to update a few Jenkins
  system variables:

- `DOCKER_CONFIG_DIR`: `/path/to/config/dir` This is the path you passed to `install-dependencies-docker`
- `MYSQL_CONFIG_DIR`: `/path/to/mysql/cnf/dir` This is the path you passed to `install-dependencies-docker`
- `MYSQL_NETWORK`: `picsure` If you plan to switch to a remote database, this needs to be changed back to `host`

6. Run the Initial Configuration Pipeline job.
   In Jenkins, you will see 5 tabs: All, Configuration, Deployment, PIC-SURE Builds, Supporting Jobs. Click the
   Configuration tab, then click the button to the right of the Initial Configuration Pipeline job. It resembles a clock
   with a green triangle on it. See Additional Information below for how to connect to a remote SQL instance.

7. Provide the following information:

    - `AUTH0_CLIENT_ID`: This is the client_id of your Auth0 Application

    - `AUTH0_CLIENT_SECRET`: This is the client_secret of your Auth0 Application

    - `AUTH0_TENANT`: This is the first part of your Auth0 domain, for example if your domain is avillachlab.auth0.com you
      would enter avillachlab in this field.

    - `EMAIL`: This is the Google account that will be the initial admin user.

    - `MIGRATION_NAME`: This is the name of the migration that will be run. If you just want the default PIC-SURE behavior use `Baseline` from the repo: https://github.com/hms-dbmi/pic-sure-migrations or fork it and add your migration. If you are a GIC Institution, use `GIC-Institution`.

    - `RELEASE_CONTROL_REPOSITORY`: This is the repo that contains the build-spec.json file for your project. This file
      controls what code is built and deployed. If you just want the default PIC-SURE behavior use this
      repo : https://github.com/hms-dbmi/baseline-pic-sure-release-control

      All PIC-SURE Java services build from the single `hms-dbmi/pic-sure` monorepo: the build-spec's
      `PSA` entry pins one ref (branch, tag, or hash) that every service job builds from
      (`services/<name>` subdirectories). A release is one monorepo ref — the remaining separate
      entries are only for genuinely separate repos (`PSF` frontend, `PSM` migrations, `DICTIONARY_ETL`).

    - `ANALYTICS_ID`: This is the Google Analytics ID for your project. If you do not have one, you can leave this blank.

    - `PUBLIC_URL`: The public URL of this site, scheme and host only, such as `https://picsure.example.org`.
      The AI Assistant tab and the adapter code the MCP server generates send users to it. Keep the default,
      `https://localhost`, for a stack used on the same machine. See [The MCP server](#the-mcp-server).

Note: Ensure none of these fields contain leading or trailing whitespace, the values must be exact. Once you have
entered the information,

8. Select an initial data set or provide your own using the "Custom" option.
    - If "Custom" is selected it is assumed you are providing your own data set via a single `allConcepts.csv` file. The
   provided `allConcepts.csv` file should be placed in the $DOCKER_CONFIG_DIR/hpds

9. Click the `Build` button.

Wait until all jobs complete. This may take several minutes. When nothing displays in the Build Queue or Build Executor
Status to the left of the page, all jobs will have completed.

10. Click the `All` tab to ensure nothing displays with a red dot next to it. If you see any red dots, please try
   restarting with a fresh install. If you consistently have one or more jobs fail and display red dots, please
   reach out to http://avillachlabsupport.hms.harvard.edu for help.

If all jobs have blue dots except the Check For Updates and Configure SSL Certificates job, which should be gray, you
can log into the UI for the first time.

11. Browse to the same domain or IP address as your Jenkins server without the `8080` port.

For example, if your server has IP `10.109.190.146`, you would browse to https://10.109.190.146

12. Log in using your Google account that you previously configured.

13. Once you have confirmed that you can access the PIC-SURE UI using your admin user, stop the jenkins server by
    running the following stop-jenkins.sh script:

sudo ./stop-jenkins.sh

## Additional Information:

- Any time you wish to update the system, please run the update-jenkins.sh script and then start the Jenkins server.
  This ensures the jenkins jobs and configurations are up to date. See [here](#updating-jenkins)

- Always stop Jenkins using the stop-jenkins.sh script when you are done to prevent unauthorized access as Jenkins
  effectively has root privileges on your server.

- To start or stop PIC-SURE use the "Start PIC-SURE" and "Stop PIC-SURE" jobs.

- The legacy JupyterHub jobs are archived under
  `initial-configuration/jenkins/jenkins-docker/archived-jobs` and are not installed into Jenkins.

- If you have an Apache HTTPD compatible certificate, chain, and key files for SSL configuration, navigate to the
  Configuration tab and run the Configure SSL Certificates job uploading your server.crt, server.chain, and server.key
  files using the Choose File buttons, then press the Build button. Once this completes, go to the Deployment tab and
  run the Deploy PIC-SURE job to restart your containers so the updated SSL configuration is used.

- As your project progresses you will run the "Check For Updates" job to pull and build the latest release of each
  component as the release control repository is updated. To deploy the latest updates after "Check For Updates" is run,
  execute the Start PIC-SURE job.

- If you would like to connect to a remote database, then run the "Configure Remote MySQL Instance" Jenkins job.
    - You need to provide remote database connection information to "Configure Remote MySQL Instance" Jenkins job
        - Hostname, Port, Database username Database password.
    - Remote Database can be on premise (you have to manage the backups other Database Administration tasks) or cloud
      such as AWS, GCP, Azure (these are fully managed services for Relational Databases)
    - Cloud - AWS - RDS
    - Cloud - Azure - Azure SQL Database
    - Cloud - GCP - Cloud SQL

## Data Loading

### Uploading HPDS-ETL Configuration

To configure how your public dataset CSV files are interpreted and ingested by the HPDS-ETL process, use the Jenkins job **Upload HPDS-ETL Dataset Configuration**.

#### Purpose

This job uploads a `config.json` file that defines metadata for each input CSV file used during ETL. Each key in the JSON maps to a CSV filename (without extension), and the associated values specify how the file’s data should be handled.

#### Example `config.json`:

```json
{
  "nhanes": {
    "dataset_name": "Nhanes",
    "dataset_name_as_root_node": true
  },
  "1000_genomes": {
    "dataset_name": "1000Genomes",
    "dataset_name_as_root_node": true
  },
  "synthea": {
    "dataset_name": "Synthea",
    "dataset_name_as_root_node": true
  }
}
```

#### Configuration Details

- Each key corresponds to a CSV filename (e.g., `nhanesAllConcepts.csv`).
- `dataset_name`: Logical name of the dataset used in HPDS and the dictionary-db.
- `dataset_name_as_root_node`: If true, all concept paths within that CSV are rooted under `\dataset_name\`.

#### Example Behavior

For `nhanesAllConcepts.csv`:

- Key: `nhanesAllConcepts`
- Dataset Name: `Nhanes`
- Concept paths will be rooted under `\nhanes\`
- The dataset and its concepts will be visible in both HPDS and the PIC-SURE dictionary-db as part of the `Nhanes` dataset.

### Manual load HPDS
- Genotype Data
  Load: [https://github.com/hms-dbmi/pic-sure-all-in-one/blob/master/hpds_geno_load.md](https://github.com/hms-dbmi/pic-sure-all-in-one/blob/master/hpds_geno_load.md)
- Phenotypic Data
  Load: [https://github.com/hms-dbmi/pic-sure-hpds-phenotype-load-example](https://github.com/hms-dbmi/pic-sure-hpds-phenotype-load-example)

### Copy HPDS data from Dev to Prod
1. Backup `$DOCKER_CONFIG_DIR/hpds/hpds.env` file for any custom environment specific configurations.
2. Copy the entire `$DOCKER_CONFIG_DIR/hpds` folder from dev to production using rsync or other method. hpds is a large directory, you'll need a strategy to either backup/snapshot current production hpds data (if desired) or notify users that the site will be unstable if syncing the folder in place.
3. Replace or update new `$DOCKER_CONFIG_DIR/hpds/hpds.env` with data in backup from step 1.

## Updating Jenkins

We recommend you update jenkins in a regular cadence. We have a script you can run to make this easy. On an instance
that is already running, it updates both the jenkins jobs and and the jenkins version the the latest in the branch of
this repository you are using. **IMPORTANT NOTE:** This script does not migrate the jenkins admin/users. However, it
does migrate your initial configurations.  (Does not impact PIC-SURE users)

1. On the host machine navigate to the `pic-sure-all-in-one` directory.
1. Run `sudo ./update-jenkins.sh`
1. If jenkins is not running run the start script `sudo ./start-jenkins.sh`
1. Follow the jenkins set up steps again.

A backup of your jenkins home can be found here: `"$DOCKER_CONFIG_DIR"/jenkins_home_bak/`

### Migrating an existing WildFly environment

Updating Jenkins installs the mono-repo jobs, but it does not create the gateway,
operations-service, or query-service environment files required to replace a legacy
WildFly deployment. For an existing Docker all-in-one installation:

1. Back up `DOCKER_CONFIG_DIR`, including the `wildfly`, `httpd`, `logging`, and
   Jenkins configuration directories.
2. Update Jenkins using the instructions above.
3. Run **Migrate PIC-SURE Environment** and review its migration summary. The job
   copies required values such as the token-introspection token, PIC-SURE database
   connection URL, username, password, and logging key into the new service env files; it also creates and
   synchronizes the new internal service tokens. WildFly remains running during this preparation step.
4. Run **PIC-SURE Database Migrations**, then run **PIC-SURE Pipeline**. The
   pipeline builds the mono-repo images and performs the Stop/Start restart that
   removes the legacy WildFly container and starts the gateway-era services.

The environment migration is idempotent and is safe to rerun after a partial
failure. It does not stop WildFly or archive the legacy configuration directory.

An environment that was migrated before `PICSURE_INTERNAL_TOKEN` existed does not
need another **Migrate PIC-SURE Environment** run. The **PIC-SURE Pipeline** sets
the token in its **Check Service Environment** stage, before anything is built. The
stage requires `query/query.env` and works with whichever of the hpds, dictionary
and visualization env files exist, so a stack without `hpds/hpds.env` passes. A
value of the form `__...__` counts as not set. When every file that holds a token
holds the same one, the stage writes that token to each file that lacks it and
leaves the rest unchanged. When no file holds a token, or when any two files hold
different tokens, the stage generates a new token and writes it to all four files
that exist, and the pipeline's restart then recreates every service that reads it.
Later steps copy the stack's token into `dictionary/dictionary.env` and
`visualization/visualization.env`, which covers a `visualization.env` the build
creates and a standalone run of the dictionary deploy job. The pipeline also adds a
missing `DICTIONARY_URL` to `hpds/hpds.env`.

**Migrate PIC-SURE Environment** fills the same files, adds the same
`DICTIONARY_URL`, and applies the same token rule: it keeps a token that every file
agrees on and generates a new one for all four files when none is set or when any
two differ. The migration does not restart anything, so a token it generates or
replaces takes effect at the next **PIC-SURE Pipeline** run, whose restart
recreates the services.

Do not run **Initial Configuration Pipeline** as an upgrade procedure for an
existing deployment.

For the PIC-SURE database connection, a `SPRING_DATASOURCE_URL` or
`SPRING_DATASOURCE_USERNAME` already set in `operations/operations.env` is kept.
Otherwise the job reads the `PicsureDS` connection from `standalone.xml`, decoding
XML entities such as `&amp;` in the URL, and when no WildFly configuration exists it
writes the operations service defaults so the settings are explicit. The summary
says which of the three happened for each key without printing the values. If the
job reports the connection as missing or unresolved, set both keys in
`operations/operations.env` and rerun.

### The MCP server

The `pic-sure-mcp` container is part of the stack. It lets an MCP client such as Claude Code
search the data dictionary and get obfuscated open-access counts through the `/picsure/mcp`
route, and the API page shows an "AI Assistant" tab with the connection steps. **Start
PIC-SURE** runs the container when `$DOCKER_CONFIG_DIR/mcp/mcp.env` exists and the image has
been built. **PIC-SURE MCP Build and Deploy** warns without building when that file is
missing, and succeeds without building when the build spec's `PSA` ref predates the MCP module.

The server needs the site's public URL twice: the AI Assistant tab prints it in the connection
steps (`VITE_MCP_URL` in `httpd/httpd.env`), and the Python, R, and bash code the server
generates sends the user's PIC-SURE token to it (`MCP_ADAPTER_BASE_URL` in `mcp/mcp.env`). Both
hold the scheme and host alone, no path, such as `https://picsure.example.org`. The default,
`https://localhost`, is right only for a stack used on the same machine.

A new install needs nothing beyond the **Initial Configuration Pipeline**. Its `PUBLIC_URL`
parameter fills both values, it writes `VITE_MCP_CONNECT=true` into `httpd/httpd.env`, and
its migration and build stages add the access rule and build the image.

An existing deployment, after updating Jenkins:

1. Run **Migrate PIC-SURE Environment**. It creates `mcp/mcp.env` from the template when the
   file does not exist, adds `MCP_SERVICE_URL` and `MCP_SERVICE_TOKEN` to
   `gateway/gateway.env`, and seeds `httpd/httpd.env` with `VITE_MCP_CONNECT=true` (only
   when the key is absent) and `VITE_MCP_URL` derived from `MCP_ADAPTER_BASE_URL`. The
   gateway and `pic-sure-mcp` must share the same `MCP_SERVICE_TOKEN`. When an existing
   `mcp/mcp.env` lacks the token, the job adds the value from `gateway.env`. When the two
   files hold different tokens, the job stops: copy one value into the other file and rerun.
   The job also stops when an existing `mcp/mcp.env` lacks `PICSURE_GATEWAY_URL` or
   `MCP_ADAPTER_BASE_URL`, or still holds a `__NAME__` placeholder; set the value and rerun.
   The job sets `GATEWAY_OPEN_ACCESS_ENABLED` in `gateway/gateway.env` to match
   `psama/psama.env`. It rebuilds `gateway.env` from the template, after saving a
   timestamped backup beside it, when the file holds an unrendered `__NAME__` placeholder or
   one of its required keys has no value.
2. Unless the stack is used on the same machine, set `MCP_ADAPTER_BASE_URL` in `mcp/mcp.env`
   to the site's public URL and run **Migrate PIC-SURE Environment** again. The second run
   points `VITE_MCP_URL` at the new value.
3. Run **PIC-SURE Database Migrations** with a migration set that adds the `PIC_SURE_MCP`
   privilege and its `AR_MCP_REQUESTS` access rule, such as the `Baseline` release that
   includes `V9__ADD_MCP_ACCESS_RULE.sql`. PSAMA denies every `/mcp` request until that
   migration runs. The `Baseline` migration grants `PIC_SURE_MCP` to the
   `Admin` and `PIC-SURE Top Admin` roles only, and never to the open-access role, which
   `pic-sure-mcp` refuses anyway. Grant it to any other role that should reach MCP. The
   assistant does not need it: `pic-sure-ai-service` reaches `/mcp` with `AI_SERVICE_TOKEN`,
   which **Migrate PIC-SURE Environment** also generates and writes to `gateway/gateway.env`
   and, when it exists, `ai-service/ai-service.env`.
4. Run **PIC-SURE Pipeline**. It builds the image, rebuilds the frontend with the new
   `httpd.env` keys, and restarts the stack.

To hide the AI Assistant tab, set `VITE_MCP_CONNECT=false` in `httpd/httpd.env` and run
**PIC-SURE Pipeline**; the migration job leaves that value alone. To keep a role off MCP,
remove `PIC_SURE_MCP` from that role, then run **Stop PIC-SURE** and **Start PIC-SURE** (or
`docker restart psama` on the host), because PSAMA caches each user's access rules. Removing
it from every role turns MCP off for the site. Deleting `mcp/mcp.env` does not, because the
next **Migrate PIC-SURE Environment** run creates it again.

Each **Migrate PIC-SURE Environment** run that rebuilds an env file keeps the old copy beside it
as `<file>.pre-migration.<timestamp>`. These backups contain secrets; delete the old ones once
the stack runs cleanly.

Two optional `mcp.env` keys set the adapter versions in the install commands the server
returns: `MCP_ADAPTER_PYTHON_MIN_VERSION` (default `3.0.0`) and `MCP_ADAPTER_R_TAG`
(default `v3.0.0`). Leave them unset until adapter releases that call the unversioned API
paths ship, then set them to those releases. Restart the stack after any `mcp.env` change.

## Users

### Adding and Removing Users

#### To add a user:

1. Click **Admin**.
2. Click **Add User**. A window appears.
3. **Adding User For** - If not Google, select the user's authentication service, also known as connection type.
4. **Email (required)** - Enter the new user's email address. Note: Duplicate email addresses can not be added to the
   same connection type.
5. **Roles** - Select one or more of the following roles for the user:

- **PIC-SURE Top Admin**: A super user who can create admins and manage user roles and privileges directly.
- **Admin**: A user who can assign roles and other privileges to users.
- **PIC-SURE User**: A normal user who can run any query including data export.
- **JupyterHub User**: A normal user who can access JupyterHub.

6. Click **Save user**.

#### To remove a user:

1. Click **Admin**.
2. Click the user you want to remove.
3. Click **Edit**.
4. **Roles** - Deselect any roles you applied to the user.
5. Click **Save user**.

To deactivate a user:

1. Click **Admin**.
2. Click the user you want to remove.
3. Click **Deactivate**.

**Note:** When you deactivate a user, the user is gone forever and their email address cannot be used for a new user. To
keep a user in the system without giving them access to PIC-SURE, follow the "To remove a user" procedure.

## MacOS - Apple Chip - M1,M2,M3,etc
### Setup Docker
- Navigate to your docker desktop.
- Go to your **Settings**
- Under General -> Virtual Machine Options—Select the following Options:
  >- Apple Virtualization Framework.
  >- Use Rosetta for x86_64/amd64 emulation on Apple Silicon
  >- VirtioFS
- Under resources -> File Sharing -> Virtual file shares
  >- Provide the path you intend to install the local all in one configuration. This is the same path specified as the first argument passed to the `install-dependencies-docker.sh`

### Setup All in One
- `cd pic-sure-all-in-one/initial-configuration`
- *Fully dockerized install.* Our current happy path.
```shell
./install-dependencies-docker.sh /path/to/desired/config/dir/ && source ~/.bashrc
```
- Continue by following the [Steps to Install on a Fresh Server](#steps-to-install-on-a-fresh-server) from step 5 onwards.
