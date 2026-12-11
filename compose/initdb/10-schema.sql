-- FreeRADIUS SQL schema (the subset this lab uses). Table and column names are
-- the ones FreeRADIUS's stock MySQL queries expect.
USE `radius`;

-- Per-user check items, e.g. Cleartext-Password := secret
CREATE TABLE IF NOT EXISTS radcheck (
  id        int unsigned NOT NULL AUTO_INCREMENT,
  username  varchar(64)  NOT NULL DEFAULT '',
  attribute varchar(64)  NOT NULL DEFAULT '',
  op        char(2)      NOT NULL DEFAULT '==',
  value     varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY username (username(32))
) ENGINE=InnoDB;

-- Per-user reply items
CREATE TABLE IF NOT EXISTS radreply (
  id        int unsigned NOT NULL AUTO_INCREMENT,
  username  varchar(64)  NOT NULL DEFAULT '',
  attribute varchar(64)  NOT NULL DEFAULT '',
  op        char(2)      NOT NULL DEFAULT '=',
  value     varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY username (username(32))
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS radgroupcheck (
  id        int unsigned NOT NULL AUTO_INCREMENT,
  groupname varchar(64)  NOT NULL DEFAULT '',
  attribute varchar(64)  NOT NULL DEFAULT '',
  op        char(2)      NOT NULL DEFAULT '==',
  value     varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY groupname (groupname(32))
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS radgroupreply (
  id        int unsigned NOT NULL AUTO_INCREMENT,
  groupname varchar(64)  NOT NULL DEFAULT '',
  attribute varchar(64)  NOT NULL DEFAULT '',
  op        char(2)      NOT NULL DEFAULT '=',
  value     varchar(253) NOT NULL DEFAULT '',
  PRIMARY KEY (id),
  KEY groupname (groupname(32))
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS radusergroup (
  id        int unsigned NOT NULL AUTO_INCREMENT,
  username  varchar(64)  NOT NULL DEFAULT '',
  groupname varchar(64)  NOT NULL DEFAULT '',
  priority  int          NOT NULL DEFAULT 1,
  PRIMARY KEY (id),
  KEY username (username(32))
) ENGINE=InnoDB;
